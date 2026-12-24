"""The small examples told in part 6, in exact fractions (standard library only)."""
from fractions import Fraction as F
import itertools

# Flow matching: noise 10, picture 2. Euler steps along the true velocity.
def sample(x, v, sched):
    for s, t in zip(sched, sched[1:]):
        x = x + (t - s) * v
    return x
for sched in ([1, 0], [1, F(1, 2), 0], [1, F(9, 10), F(1, 7), 0]):
    print("flow", [str(s) for s in sched], "->", sample(F(10), F(10 - 2), sched))

# Mamba: 'times a, plus b' steps. Two steps make one step.
def comb(p, q): return (p[0] * q[0], q[0] * p[1] + q[1])
print("times 2 plus 3, then times 5 plus 1 =", comb((2, 3), (5, 1)),
      "; from 1:", 5 * (2 * 1 + 3) + 1, "=", 10 * 1 + 16)
steps = [(2, 3), (5, 1), (3, 4), (1, 7), (2, 0), (4, 1), (1, 1), (3, 2)]
h = 1
for a, b in steps: h = a * h + b
def tree(l): return l[0] if len(l) == 1 else comb(tree(l[:len(l)//2]), tree(l[len(l)//2:]))
a, b = tree(steps); print("eight steps in a row:", h, " in halves:", a * 1 + b)

# EGNN: three atoms, a quarter turn and a shift. Messages see squared distances only.
P = [(F(0), F(0)), (F(3), F(0)), (F(1), F(2))]
def layer(P):
    out = []
    for i, x in enumerate(P):
        dx = dy = F(0)
        for j, y in enumerate(P):
            if i != j:
                d = (x[0]-y[0])**2 + (x[1]-y[1])**2
                w = 1 / (1 + d)
                dx += (x[0]-y[0]) * w; dy += (x[1]-y[1]) * w
        out.append((x[0] + dx, x[1] + dy))
    return out
move = lambda p: (-p[1] + 5, p[0] - 2)
print("turn then compute == compute then turn:", layer([move(p) for p in P]) == [move(p) for p in layer(P)])

# Mixture of experts: ask the two chosen, or ask all four with weight 0 for the rest.
experts = [lambda x: x + 1, lambda x: 3 * x, lambda x: x * x, lambda x: -x]
g = [F(0), F(1, 4), F(3, 4), F(0)]
print("moe", sum(g[e] * experts[e](F(5)) for e in range(4)) == g[1] * experts[1](F(5)) + g[2] * experts[2](F(5)))

print("order of addition:", (0.1 + 0.2) + 0.3, 0.1 + (0.2 + 0.3))
