# bge-small-jmdict

`MeaningStudent.mlpackage`, `tokenizer.json` and `manifest.json` here are part of a small model the app can
download: about 65 MB, trained to give the same vectors as Qwen3-Embedding-0.6B for short English meanings.

- **Base model:** [BAAI/bge-small-en-v1.5](https://huggingface.co/BAAI/bge-small-en-v1.5), revision
  `5c38ec7c405ec4b44b94cc5a9bb96e735b38267a`, by the Beijing Academy of Artificial Intelligence. MIT
  License, in `LICENSE`. The tokenizer is its own, unchanged.
- **Training text:** English meanings from [JMdict](https://www.edrdg.org/jmdict/j_jmdict.html), the property of
  the Electronic Dictionary Research and Development Group, used under the Group's
  [licence](https://www.edrdg.org/edrdg/licence.html) (CC BY-SA 4.0). Nothing from WaniKani, and no learner's
  answers.
- **What it imitates:** [Qwen/Qwen3-Embedding-0.6B](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B), Apache
  License 2.0.

**Changed:** the base model was trained further, given a 1,024-value output, and converted to Core ML.
[kanji-terrain](https://github.com/comebacktomorrow/kanji-terrain) has the scripts (`neural/distil`).

The weights are not here. The app downloads them from kanji-terrain's release `bge-small-jmdict-v1` and checks them
by their SHA-256.
