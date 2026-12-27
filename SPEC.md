# راسخ / Rasikh: specification v1.1.0

Free, open-source (MIT), offline app for Android: flashcards and reading pages with the same spaced repetition. An original app: own name, look, wording and decks.
It answers what reviewers of commercial flashcard apps complain about.

| Complaint found in reviews | Answer in Rasikh |
|---|---|
| Expensive subscription, daily card caps, paid images / reverse / bookmarks | Everything free, no account, no ads, no caps |
| Creating and editing needs internet | All data in SQLite on the phone |
| No text-to-speech, or per-side language | Phone TTS, language per side, hands-free listening mode |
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

## Data (SQLite, foreign keys on)
subjects(id,name,color,position) -> decks(id,subject_id,name,languages,direction,new_per_day,exam_at,position)
-> cards(id,deck_id,type,front,back,hint,images,audio,extra,tags,starred,suspended,position, scheduling fields)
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
