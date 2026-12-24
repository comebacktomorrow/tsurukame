The content displayed in Tsurukame comes from WaniKani, and its use is covered by
https://www.wanikani.com/terms, NOT the terms of the Tsurukame software license.

## About this fork

This is a personal fork of [Tsurukame](https://github.com/davidsansome/tsurukame) that remembers what you typed, and
uses it to show why an answer was wrong and to work on the items that won't stick. [What's different](#whats-different-in-this-fork) is at the end of this page.
Everything else here is Tsurukame's own README, and its App Store and TestFlight links are for Tsurukame, not this fork.

[![CircleCI](https://circleci.com/gh/davidsansome/tsurukame.svg?style=shield)](https://circleci.com/gh/davidsansome/tsurukame)

Tsurukame is an unofficial WaniKani app for iOS.  It helps you learn Japanese Kanji.

You can download the latest stable release of Tsurukame on the App Store.

[![Download on the App Store](https://devimages-cdn.apple.com/app-store/marketing/guidelines/images/badge-example-preferred.png)](https://itunes.apple.com/us/app/tsurukame-for-wanikani/id1367114761)

Or join the [TestFlight beta](https://testflight.apple.com/join/Fijye2AA)
which is updated automatically any time there's a commit to this Git repository.

# Building Tsurukame

If you want to build the iOS app yourself, you will need to change the signing identifiers.

## Change the signing identifiers
You'll have to change the app bundle identifiers in the main target and app extension to match your Apple Developer Account.

1. You will need a registered Apple Developer Account. If you don't have one, you can get one for free at [Apple Developer](https://developer.apple.com/account/).
2. Next, you will need to open Xcode, and open `ios/Tsurukame.xcworkspace`, which is what you will use to build the app.
	1. You will need to click on the Tsurukame project in the left sidebar.
	2. For each target, in its Signing & Capabilities tab, turn on the automatically manage signing checkbox, as shown in the first arrow in the screenshot below:

    <img width="300" alt="Signing & Capabilities" src="https://user-images.githubusercontent.com/46784000/86614807-2a4f2780-bf79-11ea-8de5-dd3434b48afd.png">
3. If you already know your development team identifier, skip to step 4.
	1. Change the development team and bundle identifier as shown in the second and third arrows in the screenshot.
	2. You should see the development team identifier appear, as shown at the bottom of the screenshot. 
4. Open Terminal, and ensure the current directory is in the `tsurukame` directory, or use `cd` to change it if not. Then type the following command, replacing `7B2GP77Y4A` with your development team, such as `D526893WQ3`, and `com.davidsansome.wanikani` with your identifier, such as `com.mzsanford.wanikani`:
    `utils/set-team-product.sh 7B2GP77Y4A com.davidsansome.wanikani` 

# Update the CocoaPods dependencies
First, you will need to install [CocoaPods](https://cocoapods.org) if you don't already have it. The website suggests using `sudo gem install cocoapods`.

Next, you will need to switch the current directory to the `ios` directory using `cd`. 
Finally, simply install the dependencies using `pod install` or `pod update`.

# What's different in this fork

WaniKani and Tsurukame record that an answer was wrong, but not what you typed. This version keeps every answer, to help
you learn from and understand your mistakes. What you typed stays on your phone. If you want a copy elsewhere, it can go
to your own iCloud or your own server.

It's a personal experiment to find better ways to deal with leeches: the items you keep getting wrong, however often you
review them. Your reviews still go to WaniKani, and your first answer is still the one that counts.

## Understanding a mistake

- **Why it was wrong.** The summary after a session names the slip in a wrong reading: a missing small っ, a long vowel,
  the wrong voicing. If your answer belongs to another item, it says so.
- **What you were thinking of.** Go through your mistakes one by one. Mark a near miss, or pick the item you mixed it up
  with.
- **Each item's history.** From an item's page, **View history** shows every review recorded on your phone, what you
  answered instead, and how the item is doing now.
- **Neighbours.** The same page shows what the item looks like, sounds like and means nearly the same as.

<p>
  <img src="docs/images/summary.png" width="160" alt="The summary after a session, with each wrong answer explained">
  <img src="docs/images/near-miss.png" width="160" alt="A near miss, with the slip in the reading named">
  <img src="docs/images/compare.png" width="160" alt="Going through a mistake and picking the item it was mixed up with">
  <img src="docs/images/item-history.png" width="160" alt="An item's health and its reviews over time">
  <img src="docs/images/neighbours.png" width="160" alt="A wheel of the items that look, sound or mean like this one, and past mix-ups">
</p>

## Dealing with leeches

- **Recovery.** This is what most of the rest was built for. When an item you'd already learnt falls back to Apprentice 1
  or 2, its WaniKani review is held while you work on it in three short practice sessions, at least two days apart. A
  session can ask you to pick the kanji out from its look-alikes, or the part that tells it from one of them,
  and always ends with you typing what you got wrong. Two days after the third, the WaniKani review comes back.
- **Fallen and Leeches.** Items that slipped back to Apprentice, and ones that keep failing, can have their own stacks,
  so you can review them in small batches. With Fallen on, an item's first slip also gets a short practice session.
- **Upcoming reviews by health.** Tap the bar under the graph on the home page to see how shaky the coming reviews are,
  instead of their levels.

<p>
  <img src="docs/images/home.png" width="200" alt="The home page, with upcoming reviews coloured by health and a box for each stack">
  <img src="docs/images/stacks.png" width="200" alt="The items in the Fallen stack, ready now and later">
  <img src="docs/images/question-kanji.png" width="200" alt="A practice question: which of these look-alike kanji has this meaning?">
  <img src="docs/images/question-parts.png" width="200" alt="A practice question: which radical turns 持 into the kanji for Wait?">
</p>

Recovery is still being tested, to see whether it helps more than WaniKani's own schedule. Until that's known, an app you
build yourself doesn't include its sessions. You can try the questions on any item, under Capture settings, Development,
Practice questions. The Leeches stack is on from the start. Turn Fallen on under Capture settings, Review stacks.

## Building this version

There's no App Store or TestFlight version. You need a Mac with Xcode, and a paid Apple developer account to put it on
your own phone. A free account is enough for Xcode's simulator. To use one with a phone, set `FORK_APPLE_SERVICES = NONE`
in step 1, which leaves out iCloud and web links, because Apple doesn't allow them on free accounts. That way hasn't been
tried on a phone.

It runs on iOS 15 or later, the same as Tsurukame. Older iPhones haven't been tried.

Building it is no more work than building Tsurukame:

1. **Add your settings.** Copy `ios/BuildConfigs/Local.xcconfig.example` to `Local.xcconfig` beside it, and fill in your
   bundle id and team. Leave `FORK_TEST_PLAN = NONE`. This replaces "Change the signing identifiers" above, and you can
   skip it if you only use the simulator.
2. **Build.** Open `ios/Tsurukame.xcworkspace`, not the `.xcodeproj`, and run the Tsurukame scheme. The CocoaPods are
   already in the repository.

That gives you everything above, using what WaniKani already sends to your phone. The rest is optional.

### Optional extras

| Extra | What it adds | How you get it |
|---|---|---|
| **Meaning data**, about 70 MB | Explains more wrong meanings, and fills in Neighbours | You make it from your own WaniKani account |
| **Small language model**, about 65 MB | Explains a few more wrong meanings. Needs the meaning data and iOS 16 | The app downloads it from GitHub |
| **Large language model**, about 1.2 GB, plus 2 GB that iOS builds | The same job as the small one, a little more accurately. Needs the meaning data and iOS 17 | The app downloads it from Hugging Face |

**The meaning data** isn't in this repository because it's made from WaniKani's content, which can't be shared. This is
what it changes:

| | Without it | With it |
|---|---|---|
| A wrong reading | the slip is named | the same |
| A meaning that belongs to another item: "to sell" for 待つ | explained | the same |
| A misspelt or less common meaning: "to finsh" for 始まる | no explanation | explained |
| Neighbours of 待 | 5 look-alikes, and its parts and words | 46 look-alikes, 15 that sound alike and 3 close in meaning too |

To make it, follow [kanji-terrain](https://github.com/comebacktomorrow/kanji-terrain)'s steps, then
[practice-sink](https://github.com/comebacktomorrow/practice-sink#make-the-apps-data-file-without-a-sink)'s two commands.
The first time downloads about 2.5 GB, then takes about 40 minutes, mostly waiting. Put the file in `ios/PackedData/`
and build the app again. Keep an app built with it to yourself.

**The language models** are only for a wrong meaning that no spelling match can settle, such as "voyage" for 旅行, which
gets "near meaning". They run on your phone. Choose one under Capture settings, Offline meaning labels.

- **The large one** is Qwen3-Embedding-0.6B, a public model. The meaning data was measured with it.
- **The small one** learnt to copy the large one's answers, from the words in JMdict, an open dictionary. In a check of
  685 real mistakes, only 40 needed a model, and it agreed with the large one on 33 of those. It's enough for most people.
- **Your own small one:** kanji-terrain has [the scripts](https://github.com/comebacktomorrow/kanji-terrain/tree/main/neural/distil)
  that made it. You could add your own mistakes to the training, but that takes hours and did no better here.

### Keeping a copy of your answers

<p>
  <img src="docs/images/sync.png" width="200" alt="The Sync page: keep a copy on this phone only, on your server or in iCloud">
</p>

Your phone always has your whole history, and the app works without a copy. Capture settings, Sync has one choice, and
you can change it at any time:

| Keep a copy in | What you get | What it needs |
|---|---|---|
| **This phone only** | The app sends your history nowhere. Your iPhone's own backup still includes it | Nothing |
| **My server** | A backup, your history on a new phone, a map of your mistakes, and which kanji of a word you misread | [practice-sink](https://github.com/comebacktomorrow/practice-sink), on a computer that stays on |
| **iCloud** | A backup, and your history on a new phone | A paid Apple developer account, and a build with it turned on |

When you change it, the new place is sent everything on your phone, and the old one keeps its copy.

**iCloud is off unless you build it in.** Set `FORK_APPLE_SERVICES = ICLOUD` in `Local.xcconfig`. Xcode then registers a
storage area, called a container, with your Apple account. Apple lets you hide a container but never delete it. What you
typed is encrypted, in your own private iCloud, and counts towards your storage. An iPhone and an iPad can both send to
it, but each works out its own practice, and gets the other's answers only when you choose Import history.

## For developers

- Everything this fork changes comes after Tsurukame's commit `6bf4e82` (21 December 2026).
  `git diff --stat 6bf4e82` lists every file added or changed.
- Most of the new code is in `ios/Capture/`, away from Tsurukame's own files, so its updates are easy to take in.
- [CAPTURE.md](CAPTURE.md) is the long design log behind it: what is recorded and why. It was written along the way, and
  mentions private notes that aren't here. You don't need it to build or use the app.
