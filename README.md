# راسخ · Rasikh

<img src="assets/icon.png" width="96" alt="">

Free, open-source flashcards **and reading pages** with spaced repetition for Android.
No account, no ads, no tracking, works offline. Interface in Arabic, German and English.

- Read topics page by page or answer questions; rate yourself 1 to 5 and FSRS-6 plans the next review
- Question and answer, cloze, image occlusion, reading page; images, recordings, hints, tags, bold and highlight
- Natural reading voices in Arabic (with vowels), German and English, offline after one download; numbers, units and medical
  abbreviations are read as words
- Multiple choice, writing and speaking, hands-free listening, browsing, free practice, undo
- Import from Anki (`.apkg`, `.colpkg`), Excel, CSV, pasted text; turn text into pages and questions on the phone
- PDF books in their own tab: summary, important topics and common questions per chapter, only from the text of the book;
  every card is checked against its page and opens it with the passage marked (own AI account)
- Optional: cards from text, PDF or photo with your own AI account: Gemini or OpenRouter (free), Claude, ChatGPT or any
  service with the OpenAI interface; two can work together, one writes and the other checks
- Exam date with daily plan, statistics, reminder, home-screen widget, daily local backups
- Oral exam simulation for exam files you open yourself

## Build
Flutter 3.50 or newer, Android SDK 37.

```
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

For your own signed release create `android/key.properties` with `storeFile`, `storePassword`, `keyAlias`, `keyPassword`.
Icons are rendered from `tool/icon.svg` with `node tool/render_icon.js`.

## Licence
Code and learning content: MIT. Font IBM Plex Sans Arabic: SIL OFL 1.1.
Arabic vowel model from text2tashkeel: Apache 2.0. Speech runtime sherpa-onnx: Apache 2.0. Voices Supertonic 3, downloaded by
the user from the sherpa-onnx releases: MIT licence as published there; the original model is under OpenRAIL-M.
