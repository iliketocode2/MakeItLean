# Plan: Rook & Pawn, a site for school chess clubs

Go with templates and SQLite, one small server.

- **Accounts.** Teachers sign up by email and add their students. Students log in with a class code.
- **Playing online.** Two students play on a board in the browser. We use an existing chess library for legal moves,
  checkmate and draws.
- **Clocks.** Each player has 10 minutes. The page shows both clocks.
- **Tournaments.** Teachers start one with a number of rounds. In each round, students play somebody with the same score if
  possible. Nobody plays the same person twice. With an odd number, one student has a free round, which counts as a win,
  and nobody gets two free rounds. Colors should alternate as far as possible.
- **Standings.** A win is 1 point, a draw a half. Ties are broken by the sum of the opponents' points, then by the number
  of wins.
- **Puzzles.** A daily puzzle from a public collection. Students see how many they have solved.
- **Chat.** Only ready-made phrases, such as "Good game".
- **Teacher's page.** Who played, results, and a download as CSV.
- **Badges.** For ten games, for a first win and so on.
- **Languages.** English and German.
