# AppName: Requirements (Stage 0, DRAFT for approval)

> TEMPLATE: a working example, the largest rise in a series of readings. Try the steps on it first, then write your own
> rule. Plain English, and every requirement gets an ID. Mark open questions **[DECIDE]**.

## 1. What it does
A series is a list of measurements in the order they were taken, such as water levels. The program reads many series and
says, for each one, how far the readings ever rose.

## 2. Requirements
- **R1. Largest rise.** The answer for a series is the largest difference between a reading and a later, higher one.
- **R2. No rise.** The answer is 0 if no reading is higher than one before it. That includes a series that is empty or has
  one reading.
- **R3. Input and output.** One series on each line of standard input: whole numbers below 2^32 with one space between them.
  An empty line is an empty series. The program prints one answer on a line of its own for each, in the same order. At a
  line that holds anything else it stops with exit code 1 and a message, after the answers to the lines before. It also
  ends with exit code 1 and a message if the input cannot be read or the answers cannot be written.
- **R4. Goal** (`goal.json`). As little processor time per reading as possible, on the workload in `goal/workload.py`, using
  at most 64 MB of memory.

## 3. Worked examples (`#guard` lines in `AppName/Spec/Properties.lean`)
| Series | Answer | Why |
|---|---|---|
| 5 2 4 9 1 6 | 7 | from 2 to 9 |
| 9 3 8 1 4 | 5 | from 3 to 8. The step from 1 to 9 does not count, because 9 came first |
| 8 6 3 | 0 | it never rises |

## 4. Not included
Negative numbers, decimals, a series longer than memory holds.
