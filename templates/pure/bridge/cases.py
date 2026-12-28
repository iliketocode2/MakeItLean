"""AppName's requests for `test.py`. TEMPLATE: replace all four with your function's."""

# (function, arguments, the right answer), copied by hand from REQUIREMENTS.md. These catch what the
# checker cannot: a field that `Main.lean` and `Check.lean` both read wrongly.
EXAMPLES = [
    ("maxOf", {"a": 3, "b": 5}, 5),
    ("maxOf", {"a": -2, "b": -7}, -2),
]

# (function, arguments, a wrong answer): the checker must reject each one
WRONG = [
    ("maxOf", {"a": 3, "b": 5}, 3),
    ("maxOf", {"a": -2, "b": -7}, 0),
]

# (function, arguments) the bridge must refuse: inputs the precondition does not allow, numbers of the wrong
# kind. (`test.py` itself leaves out and mistypes every field of every example.)
REFUSED = [
    ("maxOf", {"a": 3, "b": "5"}),
    ("minOf", {"a": 3, "b": 5}),
]


def random_request(rng):
    """(function, arguments): mostly ordinary values, sometimes extreme ones, sometimes ones to refuse."""
    n = lambda: rng.choice([rng.randint(-9, 9), rng.randint(-10**6, 10**6), rng.randint(-10**30, 10**30)])
    a = n()
    return "maxOf", {"a": a, "b": rng.choice([n(), a, a + 1])}
