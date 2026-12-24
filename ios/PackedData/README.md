# Packed data

What you put in this folder is copied into the app when it is built, so the app works with no sink.
git ignores everything here but this file.

| File | What it is | Without it |
|---|---|---|
| `meaning-bundle.sqlite` | The meaning data: the terrain's meanings, vectors, links and reading splits. It lets the phone label misspelt and less common meanings, and split wrong readings between a word's kanji. | Reading slips and exact meanings are still labelled, and Neighbours shows only WaniKani's own links. The rest has to come from a sink |
| `bge-small-jmdict/` | The small meaning model, about 65 MB, for the few wrong meanings the data alone can't label. It does nothing without the meaning data. | The app can download it from GitHub instead, in Capture settings |

The build says which it found (`scripts/bundle-packed-data.sh`). It fails if a file is there but
isn't one this version of the app can read: a wrong format or label version, or a model file that
doesn't match its manifest.

**Don't share a built app or this folder.** The meaning data is made from WaniKani's subjects, which
are for your own use with your own account. The model is not: it is trained on JMdict alone.

## Where they come from

- **The meaning data** is made by practice-sink from a terrain file, which kanji-terrain builds with
  your own WaniKani key.
- **The model** doesn't have to be here: the app downloads it from GitHub when you choose it in Capture
  settings. To have it in the app from the start, copy in the whole `bge-small-jmdict` folder from
  `bge-small-jmdict.zip`, on [kanji-terrain's releases](https://github.com/comebacktomorrow/kanji-terrain/releases).

## Which one the app uses

A copy fetched from a sink wins, unless it lacks something this app reads that the packed one has:
the right label rules, the reading split's tables, or the links table. So a download left over from an
older version doesn't hide newer packed data. Nothing in here is ever changed by the app.

## Credits

- JMdict: the Electronic Dictionary Research and Development Group, CC BY-SA 4.0.
- The model's base: BAAI/bge-small-en-v1.5, MIT.
