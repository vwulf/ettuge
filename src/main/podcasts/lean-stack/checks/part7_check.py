"""Part 7's long letter: halve a 97,000 character text until each piece fits 35,424."""
def leaves(l, k=2, tau=35424):
    if len(l) <= tau: return [l]
    size = -(-len(l) // k)
    return [x for i in range(0, len(l), size) for x in leaves(l[i:i + size], k, tau)]
text = "x" * 96999 + "y"
ls = leaves(text)
print("pieces:", len(ls), [len(x) for x in ls], "| whole letter, once, in order:", "".join(ls) == text)
print("calls:", 1 + len(ls) + 1, "| ceiling with eight goes each:", 8 * (1 + len(ls) + 1))
