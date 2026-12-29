"""AppName's requests for `test.py`. TEMPLATE: replace all four with your library's."""

# (function, arguments, the right answer), copied by hand from REQUIREMENTS.md. These catch what the
# checker cannot: a field that `Main.lean` and `Check.lean` both read wrongly.
EXAMPLES = [
    ("insertSorted", {"x": 3, "s": [1, 5]}, [1, 3, 5]),
    ("member", {"x": 5, "s": [1, 5]}, True),
    ("member", {"x": 3, "s": [1, 5]}, False),
    ("size", {"s": [1, 5]}, 2),
]

# (function, arguments, a wrong answer): the checker must reject each one
WRONG = [
    ("insertSorted", {"x": 3, "s": [1, 5]}, [1, 5]),
    ("member", {"x": 5, "s": [1, 5]}, False),
    ("size", {"s": [1, 5]}, 3),
]

# (function, arguments) the bridge must refuse: inputs the precondition does not allow, numbers of the wrong
# kind. (`test.py` itself leaves out and mistypes every field of every example.)
REFUSED = [
    ("insertSorted", {"x": -3, "s": [1, 5]}),
    ("member", {"x": 3, "s": [5, 1]}),
    ("remove", {"x": 3, "s": [1, 5]}),
]


def random_request(rng):
    """(function, arguments): mostly ordinary values, sometimes extreme ones, sometimes ones to refuse."""
    top = rng.choice([8, 100, 10**25])
    s = [rng.randint(0, top) for _ in range(rng.randint(0, 9))]
    if rng.random() < 0.9: s = sorted(set(s))
    x = rng.choice(s + [rng.randint(0, top)])
    return rng.choice([("insertSorted", {"x": x, "s": s}), ("member", {"x": x, "s": s}), ("size", {"s": s})])
