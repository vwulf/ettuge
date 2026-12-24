"""Reruns the JAX stories told in part 3 (CPU). pip install jax"""
import time, jax, jax.numpy as jnp

print("jax", jax.__version__)

calls = []
@jax.jit
def shout(x):
    calls.append("hello")          # a side effect, like print
    return x * 2
for i in range(3):
    shout(jnp.float32(i))
print("side effect ran", len(calls), "time(s) in 3 calls")
shout(jnp.ones(5))
print("after a call with a new shape:", len(calls))

@jax.jit
def stamp(x):
    return x + (time.time() % 1000)
a = float(stamp(jnp.float32(0))); time.sleep(1.5); b = float(stamp(jnp.float32(0)))
print("clock read twice, 1.5 s apart, same answer:", a == b)

@jax.jit
def branch(x):
    return x if x > 0 else -x
try:
    branch(jnp.float32(1.0)); print("branch: no error")
except Exception as e:
    print("branch:", type(e).__name__)
print(jax.make_jaxpr(lambda x: x * 2 + 1)(1.0))

@jax.jit
def div(x):
    return x / 0.0
print("0/0 compiled:", div(jnp.float32(0)))
