---
name: build
description: Builds a planned software project, in any language or framework, together with the few parts of it that MakeItLean proves correct, and asks the user for one review when everything is finished. Use it when the plan for a new project or a large feature is approved and the code is about to be written.
---

# Build the project, with its proven parts

You build the app as you normally would. A few of its decisions come from proven parts in `rules/<part>/`, which the plug-in's
roles build. The user reviews everything **once, at the end**.

**Until then, do not stop to ask.** Where something is open, take the safer answer and write it down as an assumption. Stop
early only if the work cannot go on at all.

## 1. Pick
If there is no `rules/PICKS.md`, use the skill `makeitlean:pick`. If it says that nothing is worth proving, build the app
normally, tell the user so in one sentence, and forget the rest of this page.

Then run `mil doctor`. If it prints FAIL, do not install anything and do not prove anything by other means: build the rest of
the app, make the affected feature refuse its action, and tell the user at the end what is missing and how to get it.

## 2. Build the parts and the app
Do the parts one after the other: each needs a lot of memory. Write the app in the meantime, if the roles can work in the
background.

For each part under "prove" in `rules/PICKS.md`:

1. Create it: `mil init <template> <Name> rules/<part>`, with the template from the file and a name of letters and digits.
   Leave out `--agent`: the plug-in brings the roles itself.
2. Start these agents, one after the other. Give each the folder, the name of the part in `rules/PICKS.md`, and what the one
   before it reported. They know their jobs; do not repeat the instructions.

   | Agent | What you ask for |
   |---|---|
   | `makeitlean:mil-spec-author` | `REQUIREMENTS.md` in the form that `mil-review --form` prints, the rule in Lean, and `bridge/Check.lean` and `bridge/cases.py` |
   | `makeitlean:mil-spec-critic` | planted mistakes that the rule must reject, every place where the Lean rule and the plain text say different things, and every assumption under "Details" that the user should decide |
   | `makeitlean:mil-implementer` | the code and `bridge/Main.lean`. Tell it how long the lists get in this app: if they can be long, copying the rule is not enough, and the time may not grow with the square of the length |
   | `makeitlean:mil-prover` | the proof, until `mil judge` prints ACCEPTED |
   | `makeitlean:mil-auditor` | `TRUST.md`, until `mil audit --allow-unfrozen` passes, and the time for the longest input |

3. Each role can write only its own files. If one reports that another's file is wrong, send that to the role that owns it,
   and then continue from there.
4. **Never weaken a rule to get a proof through,** and never let the app work around a part. If a role fails three times at
   the same point, leave the part as it is and go on. The review page will say NOT READY, and you explain why.

## 3. Connect them
- `mil-home` prints where MakeItLean is. Its `docs/INTEGRATION.md` says how an app calls a part. Copy the client into the
  app: `bridge/client.py` for Python (with a Django example there), `bridge/client.ts` for TypeScript and JavaScript on Node.js.
  For another language, follow the section "In another language", and test your client with the cases it names.
- Do what the part's `REQUIREMENTS.md` says under "The app must", including what has to be one transaction.
- Call the program in `rules/<part>/.lake/audited/`, which the audit leaves there, and make its path a setting.
- **No answer means no.** If the program is missing, refuses the request or takes too long, the app refuses the action and logs
  it. It never guesses and has no second version of the rule.
- Test the connection in the app's own tests: one case that is allowed, one that is not, and one where the program is missing.

## 4. Ask for the one review
1. Run the app's tests.
2. Run `mil-review` in the project's main folder, by that name alone and not by its path, so that the user's permission for it
   applies. It audits every part, runs the worked examples, and writes
   `rules/REVIEW.md`. If it says NOT READY, repair the cause and run it again, as far as rule 4 above allows.
   If you cannot run it, say first of all that the page is missing or outdated, and give the user the command.
3. Finish with a short message to the user:
   - what you built, and how to start it;
   - that the rules are **not approved yet**, and that `rules/REVIEW.md` is the page to read;
   - the two or three assumptions that would change most if they are wrong;
   - what did not work, and what nobody checked.

For a summary of the whole project (what is proven, tested, measured and not checked), run `mil report > rules/REPORT.md`. It runs
every audit again, so do it when the user asks for it or after they signed.

Only the user signs. Do not run `mil freeze` or `mil-review --sign`, and do not call the project ready to release before the page
says that every part is signed.

## When the user answers
- **"This rule is wrong":** start again with the spec author for that part, with the user's words, and go through all five
  roles. Then run `mil-review` again. The other parts stay as they are.
- **The part is already signed:** its files are locked. Ask the user to move its `spec.lock` away first.
- **They signed:** run `mil report > rules/REPORT.md`, and say what it says. Without the lock ids it cannot tell whose signature it
  is: remind the user to run `mil report --locks <file>` with the ids they kept, before a release.
