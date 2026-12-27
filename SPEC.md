# راسخ / Rasikh: specification v1.2.0

Free, open-source (MIT), offline app for Android: flashcards and reading pages with the same spaced repetition. An original app: own name, look, wording and decks.
It answers what reviewers of commercial flashcard apps complain about.

| Complaint found in reviews | Answer in Rasikh |
|---|---|
| Expensive subscription, daily card caps, paid images / reverse / bookmarks | Everything free, no account, no ads, no caps |
| Creating and editing needs internet | All data in SQLite on the phone |
| No text-to-speech, or per-side language | Natural voices on the phone (Arabic, German, English), language per side, hands-free listening mode |
| No speech answer | Speak or type the answer, tolerant checking |
| Browse mode removed / weak | Fast browse with swipe and flip |
| Cannot edit card or rating while studying | Edit in session, unlimited undo within the session |
| No bold / highlight | `**bold**`, `*italic*`, `==highlight==`, `{{cloze}}` |
| One image per side, no zoom | Several images per side, pinch zoom, image occlusion |
| Hard Excel import | CSV, TSV, pasted text, XLSX, Anki `.apkg` with preview |
| No reorder / move / tags | Reorder decks and cards, bulk move, tags, star, suspend |
| Opening a deck goes straight to study | Deck page with a separate button for each action |
| Search results vanish | Search text and results stay |
| Cards not seen for months | Optional exam date caps intervals; interval shown on each button |

## Reading pages
A card of type `reading` has a heading and a text and is never flipped. Two ways in: the reader (all pages of a deck,
swipe, understanding rated 1-5, then questions on the topic) and the daily session, where due pages come mixed with questions.
Rating a page that is not due yet changes nothing.

## Exam files
The app contains no exam. A `.rasikh` file may carry an `exam` object (title, facts, link, exam periods, texts in ar/en/de) next to its decks.
Opening it adds the decks and shows an exam section on that phone only: date, daily plan, topics, oral simulation.
- Decks that already exist keep their cards and progress. Deleting the subject removes the section.
- The description is part of a personal backup and never of a shared deck.
- Oral simulation: 15/30/45 min, cases and questions drawn at random with weak and unseen cards more likely,
  read aloud, own answer recorded (temporary file), model answer, self rating, result by topic, weakest first.

## Books (PDF)
Own tab, kept apart from the library, today's plan and the exam. A book is a PDF copied into the app plus its chapters.
Input: PDF file, chapters to work on, card language (default: that of the book). Output per chapter: one deck with reading pages
(summary of each important topic) and questions (those the book asks, then common ones), in the same readers as every other deck.
Accuracy, in this order; a card that fails one step is left out and counted:
1. The model may use only the text of the chapter and must quote 1-6 passages with their page.
2. On the phone: every quotation must be on a page word for word (line breaks, hyphenation, accents and Arabic letter forms ignored);
   wrong page numbers are corrected and the stored quotation is the text of the book itself.
3. On the phone: every number of the card must stand inside a quoted passage, with the same unit. 1,5 is not 15, mg is not µg.
4. A second model compares every statement with the pages. No answer counts as no.
Each card shows its pages; a tap opens the original page with the passage marked.
- Chapters: table of contents, else headings ("Kapitel 3", «الفصل الثالث»), else blocks of 15 pages.
- No size limit: the file is copied as a stream and read page by page. A PDF chosen on the text screen becomes a book, too.
- Scanned pages, and Arabic pages (PDF stores their numbers in painted order), are read from the page image; numbers of Arabic pages
  must also occur in the stored text.
- Work is saved after each part (about 42,000 characters). A daily limit moves on to the next model (see AI services), then pauses.
- States of a chapter: untouched -> partly done (next page) -> done. Pages that could not be read are listed.
Not included: figures and images of a book, password-protected files, work while the app is closed.

## AI services
Every user connects an account of their own; the app contains no key and has no server. Requests go from the phone to the service.
- Free: Google Gemini, OpenRouter (its free models). Paid by use: Claude, ChatGPT (OpenAI). Any other service with the OpenAI
  interface by its https address. A key is accepted only after the service listed its models with it.
- Keys: encrypted with the Android keystore, never in a backup, a log or an error message. Redirects are not followed.
- Model: chosen by the app from the live list of the service, or by the user.
- One or two services: one writes, the other checks. Alone, a second model of the same service checks.
- When an allowance is used up, work moves to the other service only if that one is free; a paid one is used only for the role
  the user gave it.
- Consent is asked once per service and again when the address of the own service changes.
- Failures have one form for all services: cut off (smaller part), wait, used up (next model), fault (retry, then next), and the
  final ones: wrong key, no credit, refused.

## Reading voice
- Voices: Supertonic 3, run on the phone by sherpa-onnx. The user downloads them once (128 MB, asked first, continues after a
  break, SHA-256 checked, only known file names are unpacked). After that no internet; no text leaves the phone.
- Four of ten voices are offered: those that a speech recogniser understood best in Arabic, German and English.
- Text is prepared per sentence: language by script, numbers, ranges, units, signs, Roman numerals and abbreviations as words of
  that language. Arabic nouns agree with their number. The text on the card never changes.
- Arabic vowels are added by a model on the phone and a list of medical words; vowels written by the user win; the short ending
  is dropped before a pause.
- Up to twelve sentences are made ahead of the one being read. Reading starts when, at the measured speed of the phone, no later
  sentence would be missing. A phone that would need more than 6 seconds of head start reads that text with its own voice, and
  so does the rest of a text when a sentence is more than 2.5 seconds late. The sound is still made and kept.
- When something was read aloud in the last 7 days, the sound of the text on the screen is made after 0.7 seconds, before it is
  asked for, and in the reader that of the next page.
- 5 passes for each sentence, 4 on slow phones. Speech recognition understood both as well as 8; 3 was worse in Arabic.
- The voice leaves memory after three minutes in which nothing was made.
- Without the voices, for other languages, or if the voice fails before the first word: the voice of the phone.

## Text of a book
- The whole text of a PDF can be copied, shared or saved as a text file, or copied page by page. Lines of a paragraph are joined.
- More than 200,000 characters do not fit the Android clipboard and are shared as a file.
- Pages without text are read by the AI when the user asks for it; what it read is kept and used for the cards too.

## Progress
- Adding a book: share of bytes and pages read, and the time left.
- AI work: a circle for all chapters asked for, counted in pages, with the time left; also in the notification. The first guess
  is the pace of the last book, then the pace of this one counts more and more. Waiting for a connection is not counted.
  The share never goes back and reaches 100% only at the end.

## Data (SQLite, foreign keys on)
subjects(id,name,color,position) -> decks(id,subject_id,name,languages,direction,new_per_day,exam_at,position)
-> cards(id,deck_id,type,front,back,hint,images,audio,extra,tags,starred,suspended,position, scheduling fields)
`extra` of a card from a book holds its source: book id, title, chapter, passages (page, quotation).
reviews(id,card_id,deck_id,at,confidence,duration_ms,was_new). Media are files named by SHA-1.

## State transitions
new -> learning -> review -> (confidence 1) relearning -> review. FSRS-6 via the `fsrs` package.
Confidence 1..5 maps to again, hard, good, easy, easy x1.3 interval.

## Errors
Every service returns `Result<T>`; a failure is `{success:false, errorCode, message, debugContext}`.

## Out of scope
Accounts, cloud sync, public deck marketplace, iOS/desktop builds, LaTeX, video on cards.

## Pre-mortem
1. Process killed mid-session: every rating is one DB transaction written before the next card is shown.
2. Corrupt or hostile import (zip bomb, bad paths, wrong format): size caps, names re-hashed, everything parsed before one insert transaction.
3. Clock or time-zone change: times stored in UTC; study day is computed locally and starts at 03:00.
4. AI returns malformed output, quota or timeout: strict validation, bounded wait, clear message, user reviews cards before saving.
5. Media lost or orphaned: files are written before the row; orphans removed only when older than a day; missing file shows a placeholder.
6. Reminder killed by battery saver: exact alarm (USE_EXACT_ALARM, granted at install), inexact as fallback, rescheduled at boot and on every app start.
7. Wrong or invented book content: the four checks above; planted errors are part of the tests.
8. Voice download breaks, is damaged or finds no space: it continues, is checked before use and unpacked aside; without the
   complete files the voice of the phone reads.
9. Phone too slow for the voice: see "Reading voice"; the work stays on the fast cores; sentences are kept as sound files for the next time.
10. The voice repeats or swallows syllables in long or slow sentences: parts longer than 75 characters are cut at commas and
    colons, every part is made at a fixed pace (1.3 in Arabic, 1.1 otherwise; measured with speech recognition), and the reading speed is set in the player, not in the voice.
11. The screen goes off or the phone is locked while reading: a media service with a notification ("stop") keeps the app awake,
    and the screen stays on until the user turns it off.
12. One sentence or the player fails: tried again, then the phone reads that sentence, and the reading goes on. Texts for the
    voice of the phone are cut into pieces of 600 characters. In the reader the next page follows by itself.
13. Book work and a bad connection, a busy service or a limit per minute: tried again after 5, 10, 20, 40 and 60 seconds for
    about ten minutes and said on the screen; "stop" ends a wait at once. Answers are streamed, so long ones do not time out.
14. Book work with the screen off or another app open: a data service with a notification ("stop") keeps it running. Android 15
    ends such services after some hours a day; what is finished is saved.
15. A big PDF: "copying" is shown while the file arrives, the copy in the cache is moved instead of copied again.
16. Phones with the SME unit but not SME2 (Snapdragon 8 Elite Gen 5, Galaxy S26 Ultra): the runtime picks other kernels there,
    which are reported to be slow or wrong. They are switched off for all models (`mlas.disable_kleidiai`); checked on an
    emulated SME processor: without the switch they run, with it they do not.
