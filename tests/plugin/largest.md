# The larger of two numbers

## The rule
The answer is the larger of two whole numbers. If they are equal, it is that number.

## Worked examples
| Situation | Request | Answer |
|---|---|---|
| The second is larger | `{"fn": "maxOf", "a": 3, "b": 5}` | `5` |
| A tie | `{"fn": "maxOf", "a": 4, "b": 4}` | `4` |
| Both below zero | `{"fn": "maxOf", "a": -2, "b": -7}` | `-2` |
| Nothing yet | `{"fn": "maxOf", "a": 0, "b": 0}` | `0` |
| A word instead of a number | `{"fn": "maxOf", "a": 3, "b": "5"}` | `refused` |

## Assumptions
- A tie counts as that number. The plan did not say.

## The app must
- Pass the two numbers, and show the answer.

## Requirements
- **R1. Allowed inputs.** Every pair of whole numbers.
- **R2. Correct result.** The larger one.
