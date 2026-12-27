#pragma once
#ifdef __cplusplus
extern "C" {
#endif

/// Puts a film from another container (MKV, TS, AVI ...) into a MOV that macOS can read. The picture is copied and not encoded.
/// Sound that macOS doesn't know becomes plain stereo. `sound` is the wanted stream or -1.
/// `again`: macOS can't read this kind of picture (VP9, AV1 ...), so every picture is written again in a very high quality.
/// `seconds`: only the beginning, to try whether macOS can read it. 0 is the whole film.
/// Without a target it only looks whether there is a film that can be read.
/// `tick` hears the progress from 0 to 1 and stops everything if it doesn't return 0.
/// Returns 0 if all went well, 1 if macOS can't show this kind of picture, 2 if it was stopped, otherwise a negative number of FFmpeg.
int pro_remux(const char *source, const char *target, int sound, int again, double seconds, int (*tick)(void *, double), void *context);

/// The same, but every kind of picture and sound is copied as it is. What the new container doesn't take is an error.
int pro_copy(const char *source, const char *target, int (*tick)(void *, double), void *context);

/// How many sounds a film has, or a negative number if it is none.
int pro_sounds(const char *source);

/// The very last picture of a film that macOS can't read, as red, green, blue and one empty byte per point, already in its right shape.
/// `pixels` belongs to the caller, who gives it back with free(). Returns 0, or a negative number of FFmpeg.
int pro_last_picture(const char *source, unsigned char **pixels, int *width, int *height);

/// Hands over the first pictures of such a film one after the other, small: blue, green, red and one empty byte per point, `width` x `height`.
/// The time begins at 0. `use` answers 0 when it has seen enough.
int pro_first_pictures(const char *source, double seconds, int width, int height, int (*use)(void *who, const unsigned char *pixels, int row, double time), void *who);

/// Copies parts of a film or a sound into a new file of the same kind, one after the other. Nothing is encoded.
/// `parts` holds the beginning and the end of each one in seconds, in the order of the film. Pictures begin with a full one at or before the wanted place.
/// `tick` as above. Returns 0, 2 if it was stopped, or a negative number of FFmpeg.
int pro_cut(const char *source, const char *target, const double *parts, int count, int (*tick)(void *, double), void *context);

#ifdef __cplusplus
}
#endif
