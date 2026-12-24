# Qwen3-Embedding-0.6B, 64-token Core ML function

`Qwen3Embed64.mlpackage` and `manifest.json` here are part of a model the app can download. They are
changed from, and used with:

- **[NomaDamas/qwen3-embedding-0.6b-ane](https://huggingface.co/NomaDamas/qwen3-embedding-0.6b-ane)**,
  revision `7011f9648c165a57e0c305346e469461e985d8c1`: a Core ML conversion of
- **[Qwen/Qwen3-Embedding-0.6B](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B)**, by the Qwen team,
  Alibaba Cloud.

Both are under the Apache License 2.0, in `LICENSE`.

**Changed:** `model.mlmodel` keeps only the `embed_64` function, renamed `main`, as a version 8 file, so
that iOS loads it as an ordinary model. `ios/scripts/cut-qwen-model.py` makes it from the public file and
checks that this copy is the same. `manifest.json` is this app's own. The weights, token table and
tokenizer are not here: the app downloads them unchanged from the address above and checks each by its
SHA-256.

The manifest's self-test vectors are stock Qwen3-Embedding-0.6B's own for four phrases made up for it.
