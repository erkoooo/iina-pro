#!/usr/bin/env python3
"""Turns the network "realesr-general-x4v3" of Real-ESRGAN (Xintao Wang, BSD 3-Clause) into a model for Core ML.
Only needed once, the result lies in netz/ProFein.mlpackage. Needs: pip install coremltools numpy

  python3 netz.py realesr-general-x4v3.pth realesr-general-wdn-x4v3.pth netz/ProFein.mlpackage

The two files come from https://github.com/xinntao/Real-ESRGAN/releases/tag/v0.2.5.0. They are mixed the way the authors do it:
the first one takes away noise, the second one leaves it. A third of the first keeps skin and film grain natural."""
import collections, io, pickle, sys, zipfile
import numpy as np
import coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.proto import FeatureTypes_pb2 as ft

SIDE, CLEAN = 512, 0.35


def read(path):
    """The numbers out of a file of PyTorch, without PyTorch."""
    z = zipfile.ZipFile(path)
    root = z.namelist()[0].split('/')[0]
    kinds = {'FloatStorage': np.float32, 'HalfStorage': np.float16, 'LongStorage': np.int64}

    class Reader(pickle.Unpickler):
        def find_class(self, module, name):
            if name == 'OrderedDict':
                return collections.OrderedDict
            if name == '_rebuild_tensor_v2':
                return lambda data, start, size, step, *rest: np.lib.stride_tricks.as_strided(data[start:], size, [s * data.itemsize for s in step]).copy()
            if name in kinds:
                return kinds[name]
            raise pickle.UnpicklingError(name)

        def persistent_load(self, key):
            return np.frombuffer(z.read(f'{root}/data/{key[2]}'), key[1])

    found = Reader(io.BytesIO(z.read(f'{root}/data.pkl'))).load()
    return found.get('params_ema', found.get('params', found))


def main(first, second, out):
    a, b = read(first), read(second)
    w = {k: (a[k] * CLEAN + b[k] * (1 - CLEAN)).astype(np.float32) for k in a}
    steps = sorted({int(k.split('.')[1]) for k in w})

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, SIDE, SIDE))], opset_version=ct.target.macOS13)
    def net(src):
        x = src
        for i in steps:
            one = w[f'body.{i}.weight']
            if one.ndim == 4:
                x = mb.conv(x=x, weight=one, bias=w[f'body.{i}.bias'], pad_type='custom', pad=[1, 1, 1, 1], strides=[1, 1])
            else:
                x = mb.prelu(x=x, alpha=one)
        x = mb.pixel_shuffle(x=x, upscale_factor=4)
        x = mb.add(x=x, y=mb.upsample_nearest_neighbor(x=src, scale_factor_height=4, scale_factor_width=4))
        return mb.mul(x=mb.clip(x=x, alpha=0.0, beta=1.0), y=255.0, name='dst')

    model = ct.convert(net, convert_to='mlprogram', compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.macOS13, skip_model_load=True,
                       inputs=[ct.ImageType(name='src', shape=(1, 3, SIDE, SIDE), scale=1 / 255, color_layout=ct.colorlayout.RGB)])
    # The answer is a picture as well, not a list of numbers.
    spec = model.get_spec()
    picture = spec.description.output[0].type.imageType
    picture.colorSpace, picture.width, picture.height = ft.ImageFeatureType.RGB, 4 * SIDE, 4 * SIDE
    model = ct.models.MLModel(spec, weights_dir=model.weights_dir, skip_model_load=True)
    model.author, model.license = 'Xintao Wang (Real-ESRGAN)', 'BSD 3-Clause'
    model.short_description = 'realesr-general-x4v3, four times as large'
    model.save(out)


if __name__ == '__main__':
    main(*sys.argv[1:])
