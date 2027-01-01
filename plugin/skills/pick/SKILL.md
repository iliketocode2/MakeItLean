---
name: pick
description: Reads the finished plan of a software project, in any language or framework, and decides which few parts are worth proving correct with MakeItLean, which to measure, and which to build normally. Use it once a plan for a new project or a large feature is finished and before the code is written, or when the user asks what is worth proving.
---

# Pick the parts worth proving

You have a finished plan. Decide which of its parts MakeItLean should prove, and write that to `rules/PICKS.md` in the
project's main folder. Most projects have one to three such parts, and many have none.

**Work without interrupting the user.** Do not ask questions here: where the plan leaves something open, take the safer
answer and write it down as an assumption. The user reviews everything once, when the work is finished. Change no other
file, and do not run `mil` yet.

## 1. List the parts
Go through the plan and list what it has to build, in the plan's own words. Split a part when only a piece of it is a
decision or a calculation: "comments" is storage, pages, and the rule for who may delete one. The rule is a part of its own.

## 2. Ask six questions about each part
Prove a part only if all six answers are yes.

1. **Is everything it needs handed to it?** It reads no database, clock, network or random number. The app can look those
   up first and pass them on.
2. **Is there exactly one right answer for each input, and can you say what it is without describing the code?** "The best
   order" is no rule. "Newest first, and the higher number first when the times are equal" is one. If only a detail is open, such as a tie, settle it
   with an assumption and answer yes.
3. **Would a mistake do harm, or is it slow and used all the time?** Harm means that somebody sees, does, loses or is
   refused something wrongly, and that nobody would notice soon.
4. **Can it go wrong in a way that is hard to see?** Several conditions that affect each other, ties, boundaries, or a
   shortcut for speed. A single comparison or lookup needs a test, not a proof. The same holds if every possible case fits
   in a table of about 16 lines that a person can check, counting every combination of the inputs: test all of them.
5. **Can its input be written as whole numbers, yes or no, and lists of these?** People and things become their numbers,
   roles become numbers, times become seconds. Decimals and free text do not fit.
6. **Is there a direct way to work out the answer?** Counting, adding, sorting, or going through a list are direct. "The best
   of all possible schedules, pairings or routes" is not: proving that nothing better exists can take weeks. Then prove the
   check instead of the search: "is this result allowed?" The app finds a result in any way it likes, asks the proven check
   before it stores it, and refuses it if the answer is no. The search itself is then a part of its own under
   "build normally", with tests of how good its results are.

## 3. Sort them
- **prove**: six times yes. **At most three.** If more qualify, keep those where a mistake does the most harm, and
  say in the reason of the others that they came close. Never add one to fill the list.
- **measure**: it matters how fast it is, but the time goes to a database, a network, a browser or another program. Name
  what to measure.
- **build normally**: everything else, with the usual tests. These always belong here, however much they matter:
  - passwords, sessions, tokens and encryption: use a maintained library;
  - storage, migrations, queues, pages, forms, email, and calls to other services;
  - what a well-known library does already, such as time zones, parsing or image sizes;
  - matters of taste or guesswork: search relevance, recommendations, moderation of text.

If two people can act at the same moment, a proven decision is not enough: the app must read the data and store the result
in one transaction. Say so under "The app must".

If nothing qualifies, say that plainly. It is a good result, and it saves the user hours.

## 4. Write `rules/PICKS.md`
Use exactly this form, because later steps read it. The table has one row for every part. Give each part a name of two to
six words, and put the rest under "Why": the heading of its section repeats that name word for word.

```markdown
# What is worth proving

<One or two sentences: how many parts, and why these. Or: nothing here is worth proving, and why.>

| Part | Treatment | Why |
|---|---|---|
| <part> | prove | <one line> |
| <part> | measure | <one line: what to measure> |
| <part> | build normally | <one line> |

## <the same name as in the table>
- **Folder:** `rules/<short-name>`
- **Template:** `--pure`, `--lib` or `--fast`
- **Input:** <each value, its type and its range; for a list, how long it gets in this app>
- **Answer:** <type and range, and what comes back for input that contradicts itself>
- **Rule:** <what the right answer is, in two to six plain sentences, for somebody who does not program>
- **The app must:** <what to look up and pass on, what to do with the answer, and what must be one transaction>

**Examples**
1. <input> → <answer>, because <reason>

**Assumptions**
- <what the plan did not say, and the safer answer you took>
```

One section for each part to prove, and none for the others. If you assumed something about the other parts, or found a
question that the plan leaves open there, end the file with a section `## Other assumptions` that lists it. Keep the
column "Why" to one line.

- **Template:** `--pure` for one function that must be right, `--lib` for several related ones, `--fast` only if the plan
  says that this calculation itself is slow or runs very often.
- **Examples:** at least five, worked out by hand from the rule. Take the awkward cases: nothing at all, a tie, a value
  exactly on a boundary, and two conditions that pull in opposite directions. Then work each one out a second time, with a
  short throwaway script if you can run one, written from the rule and not from your answers. Run it as a single
  `python3 -` command and save it nowhere. If you
  get another answer, or need something the rule does not say, repair the example or the rule.
- **Input that contradicts itself,** such as a team that plays itself: the answer is "no" if the part answers yes or no, and
  "no answer" otherwise.
- **Safer answer:** the one that shows less, allows less or changes less. It fills a gap in the plan. It adds no
  restriction that the plan does not hint at: name such an idea as an assumption, and follow the plan.
- **Assumptions:** put first the ones where another reading of the plan would give somebody a different answer, and say what
  the other reading is.
- **Parts that belong together:** one part for each question that the app asks. If one answer goes into another part, keep
  two parts and say so under "The app must". Use `--lib` when the app asks several questions about the same data.
- **If the app gets no answer from the proven part, it refuses the action.** It never guesses.

## 5. Check your own list
Read the table once more and try to argue each "prove" down. Would a good test do? Is it one comparison? Does the right
answer depend on taste? Would nobody be harmed? If one of these holds, move the part. Then finish with one or two
sentences to the user: how many parts, which ones, and where the file is. If you are here because the project is being built,
go straight on with the skill `makeitlean:build`.
