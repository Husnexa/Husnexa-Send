# Contributing

Thank you for helping. A few things make it easier for both of us.

**A problem.** Open an issue. Say which version you use, on which devices, what you did and what happened instead.

**An idea.** Open an issue first when it is more than a small fix. The app stays small and simple on purpose.

**A better word or a new language.** The words are in `husnexa/lib/words/`, one file for each language. Every file has the
same keys; the tests notice a missing one and a text that does not fit on the screen.

**A change of the code.**

1. Make a branch and keep the change to one thing.
2. Run the tests, `dart format --line-length 120 lib test` and `flutter analyze` in `husnexa`, and `cargo clippy` for the
   engine.
3. Add a test when you fix a mistake or add something new.
4. Open a pull request and say what changes for the user.

Please ask before you add a new library. By sending a change you agree that it is published under the
[MIT License](LICENSE).
