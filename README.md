# Simple Learn (简单学)

A local-first SwiftUI learning app for iPad that combines spaced-repetition vocabulary, wrong-answer review, spoken dictation, mental arithmetic, text-to-speech listening, and interactive reading. The app appears as **简单学** on the device and uses **SimpleXue** as its Xcode project and scheme name.

[中文使用与开发指南](README.zh-CN.md) · [iPad releases](https://github.com/hutianyi/simple-learn/releases) · [iPad changelog](CHANGELOG.md) · [Android TV reader](简单读%20-%20安卓电视版/README.md)

## What you can practice

| Module | Workflow |
| --- | --- |
| Vocabulary (简单记) | Import your own words, review in both directions with FSRS, and practice written English dictation with Apple Pencil. |
| Wrong-answer review (简单练) | Import TXT or JSON question sets, review mistakes and corrections on a spaced schedule, and resume unfinished sessions. |
| Dictation (简单默) | Use system voices to read Chinese and English word lists with repeat, countdown, and automatic advance. |
| Mental arithmetic (简单算) | Practice addition, subtraction, multiplication, division, or a mix and see timing and accuracy trends. |
| Listening (简单听) | Paste Markdown articles, play them with system English voices, and set playback order, speed, looping, or a sleep timer. |
| Reading (简单读) | Import illustrated `.simpledu` reading packs for paged reading, multiple-choice questions, and progress tracking. [Reading pack format](Modules/SimpleDu/阅读包格式-v1.md). |

The older recitation module (简单背) is hidden from the home screen. Its data remains part of whole-app backup and restore.

Weekend review: beginning with the first full weekend after the upgrade (December 26, 2026 or later), vocabulary and wrong-answer review combine Saturday and Sunday tasks into one shared workload. Mental arithmetic remains 40 questions per weekend. Existing completion records are preserved.

Version 3.1.5 counts Saturday and Sunday answers toward a shared 40-question arithmetic goal. Editing a vocabulary list invalidates earlier analysis before import. This release also includes the long-list editor and keyboard improvements from 3.1.4.

Version 3.1.3 removes the duplicate top completion card on the home screen once all daily tasks are finished, keeping only the celebration/reward card and adding a line for today's total elapsed study time when study time was recorded.

Version 3.1.2 adds a daily study flow with a remaining-time estimate, expected completion time, and progress. It asks before starting the next task, including the transition from vocabulary review to dictation. Learners can pause on the completion page. The six module cards now use two rows of three on a full-size iPad.

Version 3.0.11 ensures that words and wrong-answer batches added after daily completion, after weekend completion, or on a free day wait until the next study day (tomorrow on weekdays, Monday on weekends), and automatically repairs affected Saturday records on startup or backup restore.

Version 3.0.10 fixes a conflict that could interrupt the vocabulary module’s daily-completion celebration sound.

## Build and run on iPad

The [v3.1.5 iPad release (build 81)](https://github.com/hutianyi/simple-learn/releases/tag/v3.1.5) provides source. Use a Mac with **Xcode 27+** and an **iPad running iPadOS 27+**. Handwriting needs a compatible Apple Pencil and a physical iPad.

1. Clone the repository or download the source. Open [SimpleXue.xcodeproj](SimpleXue.xcodeproj/) and choose the **SimpleXue** scheme. The checked-in project opens without XcodeGen.
2. Under **Signing & Capabilities**, assign your development team to the app and any targets that require it. Use your own unique bundle identifiers for local installation and keep them consistent across upgrades.
3. Choose your iPad and press **Run**. Follow the device and Xcode prompts for trust, signing, and Developer Mode.

The first build may need network access to resolve the pinned `swift-fsrs` dependency. System voice downloads may also need an internet connection. See the [developer guide in Chinese](README.zh-CN.md#验证) for the existing core and build checks.

## Data and limits

Bring your own word lists, questions, articles, and reading packs. The project stores study data on the device, with no account, analytics, or cloud sync. Use **备份与恢复** on the home screen to export a whole-app backup. [Backup and migration guide](README.zh-CN.md#数据与迁移).

The optional **求助 ChatGPT** action in wrong-answer review copies the question and a prompt to the clipboard for you to paste and send. The app does not call an AI API.

The [Android TV reader](简单读%20-%20安卓电视版/README.md) is built separately. It shares the `.simpledu` file format and keeps its own version history and progress. See the [TV changelog](简单读%20-%20安卓电视版/CHANGELOG.md).

## Standalone projects

These repositories are the separate apps from which the corresponding iPad modules were integrated. Their requirements and workflows can differ from Simple Learn.

- [Word Memory Cards (简单记)](https://github.com/hutianyi/word-memory-cards) for vocabulary and handwriting practice
- [Simple Lian (简单练)](https://github.com/hutianyi/simple-lian) for wrong-answer review
- [iOS Dictation (简单默)](https://github.com/hutianyi/ios-dictation-app) for spoken dictation on iPhone and iPad
- [Simple Suan (简单算)](https://github.com/hutianyi/simple-suan) for mental arithmetic

## License and attribution

[MIT License](LICENSE). See [NOTICE](NOTICE) and [Attributions](Attributions/README.md) for the original module notices and third-party credits, including [swift-fsrs](https://github.com/open-spaced-repetition/swift-fsrs).
