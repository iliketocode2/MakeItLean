"""Inputs for the parts that random numbers would not reach: tables in which users really follow the authors."""


def feed_once(rng):
    n, users = rng.choice([0, 1, 2, 5, 30, 60, 120]), rng.randint(1, 8)
    clock, times = rng.randint(0, 50), []
    for _ in range(n): clock += rng.choice([0, 0, 1, 3]); times.append(clock)
    if times and rng.random() < 0.3:  # out of order in one place, or everywhere
        if rng.random() < 0.5: times[rng.randrange(n)] = rng.randint(0, clock + 5)
        else: rng.shuffle(times)
    authors = [rng.randrange(users) for _ in range(n)]
    follows = [rng.randrange(users + 2) for _ in range(rng.randint(0, 6))]  # some twice, some who never wrote
    return [authors, times, follows, rng.choice([0, clock, clock + 1, 2**32 - 1, rng.randint(0, clock + 2)])]


def followed_once(rng):
    users, rows = rng.randint(1, 6), rng.randint(0, 60)
    froms, tos = ([rng.randrange(users) for _ in range(rows)] for _ in range(2))
    if rng.random() < 0.5: froms.sort()
    return [froms, tos[:rng.choice([rows, rows, rows, rows // 2])], rng.randrange(users + 1)]


def merge_once(rng):
    """Two lists of numbers that fall, some in both, as the index and the page so far are."""
    top = rng.choice([5, 30, 100, 2**32 - 1])
    return [sorted({rng.randint(0, top) for _ in range(rng.choice([0, 1, 5, 19, 20, 21, 40]))}, reverse=True) for _ in range(2)]
