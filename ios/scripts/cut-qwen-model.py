#!/usr/bin/env python3
"""FORK-ONLY. Makes the small Core ML model file the app carries for Qwen
(PublicModels/qwen3-port-b) from the public one, so anyone can check where it came from.

The public package (Hugging Face NomaDamas/qwen3-embedding-0.6b-ane, revision
7011f9648c165a57e0c305346e469461e985d8c1) holds one function for each text length, embed_64 to
embed_2048, which iOS can't load through the call the app uses. This keeps embed_64 alone, renames it
main and lowers the file's version from 9 to 8. The weights are not touched: the app downloads them
as they are.

    python3 scripts/cut-qwen-model.py <public model.mlmodel> [<file to write>]

Needs coremltools (only its file format). With no file to write it only compares. Exits 1 when what
it made differs from the app's copy.
"""
import hashlib
import sys
from pathlib import Path

from coremltools.proto import Model_pb2

PUBLIC_SHA256 = "d01663b07c05f27b725e90428b25e61507dce4e118736ddaab304a508f1973f2"
SHIPPED = (Path(__file__).resolve().parents[1] /
           "PublicModels/qwen3-port-b/Qwen3Embed64.mlpackage/Data/com.apple.CoreML/model.mlmodel")


def cut(public):
    spec = Model_pb2.Model()
    spec.ParseFromString(public)
    embed = next(f for f in spec.description.functions if f.name == "embed_64")
    out = Model_pb2.Model()
    out.CopyFrom(spec)
    out.specificationVersion = 8
    description = out.description
    del description.functions[:]
    description.defaultFunctionName = ""
    for field in ("input", "output", "state"):
        del getattr(description, field)[:]
        getattr(description, field).extend(getattr(embed, field))
    program = out.mlProgram
    main = program.functions["embed_64"]
    keep = type(main)()
    keep.CopyFrom(main)
    for name in list(program.functions):
        del program.functions[name]
    program.functions["main"].CopyFrom(keep)
    return out


def main():
    public = Path(sys.argv[1]).expanduser().read_bytes()
    if hashlib.sha256(public).hexdigest() != PUBLIC_SHA256:
        sys.exit("this is not the public model.mlmodel of that revision")
    made = cut(public)
    if len(sys.argv) > 2:
        Path(sys.argv[2]).write_bytes(made.SerializeToString(deterministic=True))
    shipped = Model_pb2.Model()
    shipped.ParseFromString(SHIPPED.read_bytes())
    if made == shipped:
        print("the same as the app's copy")
        return
    print("DIFFERS from the app's copy")
    for name in ("specificationVersion", "description", "mlProgram"):
        print(" ", name, "same" if getattr(made, name) == getattr(shipped, name) else "differs")
    sys.exit(1)


if __name__ == "__main__":
    main()
