//
//  ProRemux.c
//  IINA Pro
//
//  Films from other containers for the parts of the app that need AVFoundation.
//

#include "ProRemux.h"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/mathematics.h>
#include <libswscale/swscale.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  AVFormatContext *in, *out;
  AVCodecContext *decoder;
  AVPacket *packet, *raw;
  AVFrame *frame;
  /// Streams of the source, -1 if there is none.
  int picture, sound;
  AVStream *film, *tone;
  /// Samples written so far, if the sound is converted.
  int64_t written;
  /// Where the film begins, in microseconds. Both streams are moved by the same amount.
  int64_t origin;
} Job;

static int knows_picture(enum AVCodecID id) {
  return id == AV_CODEC_ID_H264 || id == AV_CODEC_ID_HEVC || id == AV_CODEC_ID_MPEG4 || id == AV_CODEC_ID_PRORES || id == AV_CODEC_ID_MJPEG;
}

static int knows_sound(enum AVCodecID id) {
  return id == AV_CODEC_ID_AAC || id == AV_CODEC_ID_AC3 || id == AV_CODEC_ID_EAC3 || id == AV_CODEC_ID_MP3 || id == AV_CODEC_ID_ALAC;
}

/// Adds one channel to a side, as numbers from -1 to 1.
static void add(const AVFrame *f, int channel, float gain, int from, float *out, int count) {
  const int flat = av_sample_fmt_is_planar(f->format), step = flat ? 1 : f->ch_layout.nb_channels;
  const uint8_t *data = flat ? f->extended_data[channel] : f->extended_data[0];
  const int first = from * step + (flat ? 0 : channel);
#define EACH(TYPE, MOVE, SCALE) { const TYPE *p = (const TYPE *)data + first; const float g = gain * (float)(SCALE); for (int i = 0; i < count; i++) out[i] += ((float)p[i * step] - MOVE) * g; }
  switch (av_get_packed_sample_fmt(f->format)) {
    case AV_SAMPLE_FMT_U8: EACH(uint8_t, 128, 1 / 128.0) break;
    case AV_SAMPLE_FMT_S16: EACH(int16_t, 0, 1 / 32768.0) break;
    case AV_SAMPLE_FMT_S32: EACH(int32_t, 0, 1 / 2147483648.0) break;
    case AV_SAMPLE_FMT_S64: EACH(int64_t, 0, 1 / 9223372036854775808.0) break;
    case AV_SAMPLE_FMT_FLT: EACH(float, 0, 1) break;
    case AV_SAMPLE_FMT_DBL: EACH(double, 0, 1) break;
    default: break;
  }
#undef EACH
}

/// How loud every channel is on the left and on the right, so that films in 5.1 keep their voices.
static float mix(const AVChannelLayout *layout, float gain[][2]) {
  const int n = layout->nb_channels;
  float left = 0, right = 0;
  for (int c = 0; c < n; c++) {
    float l = 0, r = 0;
    switch (n == 1 ? AV_CHAN_FRONT_CENTER : av_channel_layout_channel_from_index(layout, c)) {
      case AV_CHAN_FRONT_LEFT: l = 1; break;
      case AV_CHAN_FRONT_RIGHT: r = 1; break;
      case AV_CHAN_FRONT_CENTER: l = r = 0.707f; break;
      case AV_CHAN_SIDE_LEFT: case AV_CHAN_BACK_LEFT: l = 0.707f; break;
      case AV_CHAN_SIDE_RIGHT: case AV_CHAN_BACK_RIGHT: r = 0.707f; break;
      case AV_CHAN_BACK_CENTER: l = r = 0.5f; break;
      case AV_CHAN_LOW_FREQUENCY: break;
      // Unknown order: every second one belongs to the other side.
      default: if (c % 2) r = 0.707f; else l = 0.707f;
    }
    gain[c][0] = l; gain[c][1] = r; left += l; right += r;
  }
  return fmaxf(1, fmaxf(left, right));
}

static int put_sound(Job *j, const AVFrame *f, int count) {
  int bad = av_new_packet(j->raw, count * 4);
  if (bad < 0) return bad;
  int16_t *out = (int16_t *)j->raw->data;
  if (!f) memset(out, 0, (size_t)count * 4);
  else {
    float gain[64][2];
    AVChannelLayout layout = {0};
    const int n = f->ch_layout.nb_channels;
    if (n < 1 || n > 64) return AVERROR_INVALIDDATA;
    if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&layout, n); else if ((bad = av_channel_layout_copy(&layout, &f->ch_layout)) < 0) return bad;
    const float most = mix(&layout, gain);
    av_channel_layout_uninit(&layout);
    for (int side = 0; side < 2; side++) {
      float sum[1024];
      for (int from = 0; from < count; from += 1024) {
        const int part = count - from < 1024 ? count - from : 1024;
        memset(sum, 0, sizeof(sum));
        for (int c = 0; c < n; c++) if (gain[c][side] > 0) add(f, c, gain[c][side] / most, from, sum, part);
        for (int i = 0; i < part; i++) out[2 * (from + i) + side] = (int16_t)lrintf(fmaxf(-1, fminf(1, sum[i])) * 32767);
      }
    }
  }
  j->raw->stream_index = j->tone->index;
  j->raw->flags |= AV_PKT_FLAG_KEY;
  j->raw->duration = count;
  j->raw->pts = j->raw->dts = j->written;
  j->written += count;
  av_packet_rescale_ts(j->raw, (AVRational){1, j->tone->codecpar->sample_rate}, j->tone->time_base);
  return av_interleaved_write_frame(j->out, j->raw);
}

static int decode_sound(Job *j, const AVPacket *packet) {
  int bad = avcodec_send_packet(j->decoder, packet);
  // A damaged piece of sound is no reason to give up the film.
  if (bad < 0 && bad != AVERROR_EOF) return 0;
  while ((bad = avcodec_receive_frame(j->decoder, j->frame)) >= 0) {
    const int rate = j->tone->codecpar->sample_rate;
    if (j->frame->best_effort_timestamp != AV_NOPTS_VALUE) {
      const int64_t at = av_rescale_q(j->frame->best_effort_timestamp, j->in->streams[j->sound]->time_base, AV_TIME_BASE_Q) - j->origin;
      int64_t gap = av_rescale(at, rate, AV_TIME_BASE) - j->written;
      // Sound from before the first picture.
      if (gap <= -j->frame->nb_samples) { av_frame_unref(j->frame); continue; }
      // Where nothing was recorded there is silence, otherwise the sound would come too early.
      while (gap > rate / 25) { const int n = gap > rate ? rate : (int)gap; if ((bad = put_sound(j, NULL, n)) < 0) return bad; gap -= n; }
    }
    bad = put_sound(j, j->frame, j->frame->nb_samples);
    av_frame_unref(j->frame);
    if (bad < 0) return bad;
  }
  return bad == AVERROR(EAGAIN) || bad == AVERROR_EOF ? 0 : bad == AVERROR(ENOMEM) ? bad : 0;
}

static int prepare(Job *j, const char *source, const char *target, int sound) {
  int bad;
  if ((bad = avformat_open_input(&j->in, source, NULL, NULL)) < 0) return bad;
  j->in->flags |= AVFMT_FLAG_GENPTS;
  if ((bad = avformat_find_stream_info(j->in, NULL)) < 0) return bad;
  j->picture = av_find_best_stream(j->in, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (j->picture < 0 || (j->in->streams[j->picture]->disposition & AV_DISPOSITION_ATTACHED_PIC)) return 1;
  AVStream *video = j->in->streams[j->picture];
  if (!knows_picture(video->codecpar->codec_id)) return 1;
  if (!target) return 0;
  const int wanted = sound >= 0 && sound < (int)j->in->nb_streams && j->in->streams[sound]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO;
  j->sound = wanted ? sound : av_find_best_stream(j->in, AVMEDIA_TYPE_AUDIO, -1, j->picture, NULL, 0);
  for (unsigned i = 0; i < j->in->nb_streams; i++) if ((int)i != j->picture && (int)i != j->sound) j->in->streams[i]->discard = AVDISCARD_ALL;

  if ((bad = avformat_alloc_output_context2(&j->out, NULL, "mov", target)) < 0) return bad;
  if (!(j->film = avformat_new_stream(j->out, NULL))) return AVERROR(ENOMEM);
  if ((bad = avcodec_parameters_copy(j->film->codecpar, video->codecpar)) < 0) return bad;
  // Apple only takes HEVC with this name.
  j->film->codecpar->codec_tag = video->codecpar->codec_id == AV_CODEC_ID_HEVC ? MKTAG('h', 'v', 'c', '1') : 0;
  j->film->time_base = video->time_base;
  j->film->avg_frame_rate = video->avg_frame_rate;
  j->film->sample_aspect_ratio = j->film->codecpar->sample_aspect_ratio = av_guess_sample_aspect_ratio(j->in, video, NULL);

  if (j->sound >= 0) {
    AVStream *audio = j->in->streams[j->sound];
    if (audio->codecpar->sample_rate < 1) j->sound = -1;
    else if (!(j->tone = avformat_new_stream(j->out, NULL))) return AVERROR(ENOMEM);
    else if (knows_sound(audio->codecpar->codec_id)) {
      if ((bad = avcodec_parameters_copy(j->tone->codecpar, audio->codecpar)) < 0) return bad;
      j->tone->codecpar->codec_tag = 0;
      j->tone->time_base = audio->time_base;
    } else {
      const AVCodec *codec = avcodec_find_decoder(audio->codecpar->codec_id);
      if (!codec) return AVERROR_DECODER_NOT_FOUND;
      if (!(j->decoder = avcodec_alloc_context3(codec))) return AVERROR(ENOMEM);
      if ((bad = avcodec_parameters_to_context(j->decoder, audio->codecpar)) < 0) return bad;
      j->decoder->pkt_timebase = audio->time_base;
      if ((bad = avcodec_open2(j->decoder, codec, NULL)) < 0) return bad;
      AVCodecParameters *p = j->tone->codecpar;
      p->codec_type = AVMEDIA_TYPE_AUDIO; p->codec_id = AV_CODEC_ID_PCM_S16LE; p->format = AV_SAMPLE_FMT_S16; p->sample_rate = audio->codecpar->sample_rate;
      p->bits_per_coded_sample = 16; p->block_align = 4; p->bit_rate = (int64_t)p->sample_rate * 32;
      av_channel_layout_default(&p->ch_layout, 2);
      j->tone->time_base = (AVRational){1, p->sample_rate};
    }
  }
  if ((bad = avio_open(&j->out->pb, target, AVIO_FLAG_WRITE)) < 0) return bad;
  return avformat_write_header(j->out, NULL) < 0 ? AVERROR_MUXER_NOT_FOUND : 0;
}

static int copy(Job *j, int (*tick)(void *, double), void *context) {
  const double length = j->in->duration > 0 ? (double)j->in->duration : 0;
  int bad, begun = 0;
  unsigned round = 0;
  while ((bad = av_read_frame(j->in, j->packet)) >= 0) {
    AVPacket *p = j->packet;
    AVStream *from = j->in->streams[p->stream_index];
    const int film = p->stream_index == j->picture;
    if (!film && p->stream_index != j->sound) { av_packet_unref(p); continue; }
    if (!begun) {
      // Nothing can be shown before the first complete picture.
      const int64_t t = p->pts != AV_NOPTS_VALUE ? p->pts : p->dts;
      if (!film || !(p->flags & AV_PKT_FLAG_KEY) || t == AV_NOPTS_VALUE) { av_packet_unref(p); continue; }
      begun = 1;
      j->origin = av_rescale_q(t, from->time_base, AV_TIME_BASE_Q);
    }
    if (round++ % 64 == 0) {
      const int64_t t = p->pts != AV_NOPTS_VALUE ? p->pts : p->dts;
      const double at = t == AV_NOPTS_VALUE || length <= 0 ? 0 : (av_rescale_q(t, from->time_base, AV_TIME_BASE_Q) - j->origin) / length;
      if (tick && tick(context, fmax(0, fmin(1, at)))) { av_packet_unref(p); return 2; }
    }
    if (!film && j->decoder) { bad = decode_sound(j, p); av_packet_unref(p); if (bad < 0) return bad; continue; }
    AVStream *to = film ? j->film : j->tone;
    const int64_t shift = av_rescale_q(j->origin, AV_TIME_BASE_Q, from->time_base);
    if (p->pts != AV_NOPTS_VALUE) p->pts -= shift;
    if (p->dts != AV_NOPTS_VALUE) p->dts -= shift;
    // Sound from before the first picture.
    if (!film && p->pts != AV_NOPTS_VALUE && p->pts < 0) { av_packet_unref(p); continue; }
    p->stream_index = to->index;
    p->pos = -1;
    av_packet_rescale_ts(p, from->time_base, to->time_base);
    if ((bad = av_interleaved_write_frame(j->out, p)) < 0 && bad != AVERROR(EINVAL)) return bad;
  }
  if (bad != AVERROR_EOF && !begun) return bad;
  if (!begun) return AVERROR_INVALIDDATA;
  if (j->decoder && (bad = decode_sound(j, NULL)) < 0) return bad;
  bad = av_write_trailer(j->out);
  if (bad >= 0 && j->out->pb && j->out->pb->error < 0) bad = j->out->pb->error;
  return bad < 0 ? bad : 0;
}

int pro_remux(const char *source, const char *target, int sound, int (*tick)(void *, double), void *context) {
  Job j = {0};
  j.picture = j.sound = -1;
  int result = AVERROR(ENOMEM);
  if ((j.packet = av_packet_alloc()) && (j.raw = av_packet_alloc()) && (j.frame = av_frame_alloc())) {
    result = prepare(&j, source, target, sound);
    if (result == 0 && target) result = copy(&j, tick, context);
  }
  av_packet_free(&j.packet);
  av_packet_free(&j.raw);
  av_frame_free(&j.frame);
  avcodec_free_context(&j.decoder);
  if (j.out) { if (j.out->pb) avio_closep(&j.out->pb); avformat_free_context(j.out); }
  avformat_close_input(&j.in);
  return result;
}

// MARK: - The last picture

/// Decodes everything from `from` (microseconds, below 0: from the beginning) and leaves the last picture in `last`.
static int read_to_end(AVFormatContext *in, AVCodecContext *decoder, int stream, int64_t from, AVFrame *last) {
  AVPacket *packet = av_packet_alloc();
  AVFrame *frame = av_frame_alloc();
  int code = packet && frame ? 0 : AVERROR(ENOMEM), end = 0;
  if (!code && from >= 0) { code = av_seek_frame(in, -1, from, AVSEEK_FLAG_BACKWARD); avcodec_flush_buffers(decoder); }
  while (!code && !end) {
    if (av_read_frame(in, packet) < 0) { end = 1; avcodec_send_packet(decoder, NULL); }
    else if (packet->stream_index == stream) avcodec_send_packet(decoder, packet);
    av_packet_unref(packet);
    while (avcodec_receive_frame(decoder, frame) == 0) {
      // Pictures in front of a jump into the middle can be broken.
      if (!(frame->flags & AV_FRAME_FLAG_CORRUPT) || !last->data[0]) { av_frame_unref(last); av_frame_move_ref(last, frame); }
      else av_frame_unref(frame);
    }
  }
  av_packet_free(&packet);
  av_frame_free(&frame);
  return code ? code : last->data[0] ? 0 : AVERROR(ENODATA);
}

int pro_last_picture(const char *source, unsigned char **pixels, int *width, int *height) {
  AVFormatContext *in = NULL;
  AVCodecContext *decoder = NULL;
  AVFrame *last = av_frame_alloc();
  struct SwsContext *paint = NULL;
  const AVCodec *codec = NULL;
  *pixels = NULL;
  int code = last ? avformat_open_input(&in, source, NULL, NULL) : AVERROR(ENOMEM);
  if (!code) code = avformat_find_stream_info(in, NULL);
  if (code >= 0) code = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, &codec, 0);
  if (code < 0) goto done;
  const int stream = code;
  AVStream *film = in->streams[stream];
  decoder = avcodec_alloc_context3(codec);
  if (!decoder) { code = AVERROR(ENOMEM); goto done; }
  if ((code = avcodec_parameters_to_context(decoder, film->codecpar)) < 0) goto done;
  decoder->pkt_timebase = film->time_base;
  decoder->thread_count = 0;
  if ((code = avcodec_open2(decoder, codec, NULL)) < 0) goto done;
  for (unsigned i = 0; i < in->nb_streams; i++) if ((int)i != stream) in->streams[i]->discard = AVDISCARD_ALL;
  // Near the end first. If nothing comes there, the whole film once.
  const int64_t begin = in->start_time == AV_NOPTS_VALUE ? 0 : in->start_time;
  code = in->duration > 10 * (int64_t)AV_TIME_BASE ? read_to_end(in, decoder, stream, begin + in->duration - 4 * (int64_t)AV_TIME_BASE, last) : AVERROR(ENODATA);
  if (code < 0) code = read_to_end(in, decoder, stream, begin, last);
  if (code < 0) code = read_to_end(in, decoder, stream, -1, last);
  if (code < 0) goto done;

  // Points that are not square become square, the way the film is shown.
  const AVRational shape = av_guess_sample_aspect_ratio(in, film, last);
  const int w = last->width, h = last->height, wide = shape.num > 0 && shape.den > 0 ? (int)lrint((double)w * shape.num / shape.den) : w;
  const int high = last->color_range == AVCOL_RANGE_JPEG;
  int matrix = last->colorspace;
  if (matrix == AVCOL_SPC_UNSPECIFIED || matrix == AVCOL_SPC_RGB) matrix = h > 576 || w > 1024 ? AVCOL_SPC_BT709 : AVCOL_SPC_SMPTE170M;
  paint = sws_getContext(w, h, last->format, wide, h, AV_PIX_FMT_RGB0, SWS_BICUBIC | SWS_ACCURATE_RND | SWS_FULL_CHR_H_INT, NULL, NULL, NULL);
  unsigned char *out = malloc((size_t)wide * 4 * (size_t)h);
  if (!paint || !out) { free(out); code = AVERROR(EINVAL); goto done; }
  sws_setColorspaceDetails(paint, sws_getCoefficients(matrix), high, sws_getCoefficients(SWS_CS_DEFAULT), 1, 0, 1 << 16, 1 << 16);
  uint8_t *const to[4] = {out, NULL, NULL, NULL};
  const int step[4] = {wide * 4, 0, 0, 0};
  sws_scale(paint, (const uint8_t *const *)last->data, last->linesize, 0, h, to, step);
  *pixels = out;
  *width = wide;
  *height = h;
  code = 0;
done:
  sws_freeContext(paint);
  avcodec_free_context(&decoder);
  avformat_close_input(&in);
  av_frame_free(&last);
  return code;
}

int pro_first_pictures(const char *source, double seconds, int width, int height, int (*use)(void *who, const unsigned char *pixels, int row, double time), void *who) {
  AVFormatContext *in = NULL;
  AVCodecContext *decoder = NULL;
  AVPacket *packet = av_packet_alloc();
  AVFrame *frame = av_frame_alloc();
  struct SwsContext *paint = NULL;
  const AVCodec *codec = NULL;
  uint8_t *out = malloc((size_t)width * 4 * (size_t)height);
  int code = packet && frame && out ? avformat_open_input(&in, source, NULL, NULL) : AVERROR(ENOMEM), end = 0;
  if (!code) code = avformat_find_stream_info(in, NULL);
  if (code >= 0) code = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, &codec, 0);
  if (code < 0) goto done;
  const int stream = code;
  AVStream *film = in->streams[stream];
  if (!(decoder = avcodec_alloc_context3(codec))) { code = AVERROR(ENOMEM); goto done; }
  if ((code = avcodec_parameters_to_context(decoder, film->codecpar)) < 0) goto done;
  decoder->pkt_timebase = film->time_base;
  decoder->thread_count = 0;
  if ((code = avcodec_open2(decoder, codec, NULL)) < 0) goto done;
  for (unsigned i = 0; i < in->nb_streams; i++) if ((int)i != stream) in->streams[i]->discard = AVDISCARD_ALL;
  const double begin = in->start_time == AV_NOPTS_VALUE ? 0 : in->start_time / (double)AV_TIME_BASE;
  code = 0;
  while (!end) {
    int sent = 0;
    if (av_read_frame(in, packet) < 0) { end = 1; sent = 1; avcodec_send_packet(decoder, NULL); }
    else if (packet->stream_index == stream) { sent = 1; avcodec_send_packet(decoder, packet); }
    av_packet_unref(packet);
    while (sent && avcodec_receive_frame(decoder, frame) == 0) {
      const double time = frame->best_effort_timestamp == AV_NOPTS_VALUE ? -1 : frame->best_effort_timestamp * av_q2d(film->time_base) - begin;
      if (time > seconds) end = 1;
      else if (time >= 0) {
        paint = sws_getCachedContext(paint, frame->width, frame->height, frame->format, width, height, AV_PIX_FMT_BGR0, SWS_AREA, NULL, NULL, NULL);
        if (!paint) { code = AVERROR(EINVAL); goto done; }
        uint8_t *const to[4] = {out, NULL, NULL, NULL};
        const int step[4] = {width * 4, 0, 0, 0};
        sws_scale(paint, (const uint8_t *const *)frame->data, frame->linesize, 0, frame->height, to, step);
        if (!use(who, out, step[0], time)) end = 1;
      }
      av_frame_unref(frame);
      if (end) break;
    }
  }
done:
  sws_freeContext(paint);
  free(out);
  av_frame_free(&frame);
  av_packet_free(&packet);
  avcodec_free_context(&decoder);
  avformat_close_input(&in);
  return code;
}
