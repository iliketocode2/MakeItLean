"""Inputs that random numbers would seldom reach: `mil native` tries these too. One function for each part."""


def largest_rise(rng):
    """Readings that drift up or down, so that the largest rise is not simply from about 0 to about the top."""
    r, drift, out = rng.choice([0, 1000, 2**31, 2**32 - 1]), rng.choice([-9, -1, 0, 1, 9]), []
    for _ in range(rng.choice([0, 1, 2, 3, 10, 100])):
        r = min(max(r + drift + rng.randint(-20, 20), 0), 2**32 - 1); out.append(r)
    return [out]
