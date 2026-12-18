"""Export the coursework oracles to JSON fixtures, once.

The Lean pages check themselves against these files; CI never runs Python.

    python3 -I export.py /path/to/snippets/src/main/python

Needs numpy, scikit-learn, pandas, scipy and nltk==3.5 with its "punkt" model
(the unit-test modules import them; see `corpus` for why 3.5). For each graded
assignment it imports its `w*_unittest.py`, finds every
`test_cases = [...]` literal by parsing the test functions, evaluates it in the
module's namespace (so inputs such as the make_blobs data are the ones the
grader used), and writes the cases, with arrays as nested lists, to
`<name>.json`. Cases that need files the repository doesn't have (pickled
weights) are skipped and listed under "skipped". A few datasets the pages train
on are written beside them.
"""
import ast, importlib.util, json, os, sys, types
import numpy as np

# C2 W1's test module imports jax.numpy only for arrays; numpy stands in for it.
_jax = types.ModuleType("jax")
_jax.numpy = np
sys.modules.setdefault("jax", _jax)
sys.modules.setdefault("jax.numpy", np)
# NLP C2 W4's test module imports expand_dims from where numpy 1 kept it.
_sb = types.ModuleType("numpy.lib.shape_base")
_sb.expand_dims = np.expand_dims
sys.modules.setdefault("numpy.lib.shape_base", _sb)

SNIPPETS = sys.argv[1] if len(sys.argv) > 1 else "."
OUT = os.path.dirname(os.path.abspath(__file__))


def to_json(x):
    if isinstance(x, np.ndarray):
        return to_json(x.tolist())
    if isinstance(x, (np.floating,)):
        return float(x)
    if isinstance(x, (np.integer,)):
        return int(x)
    if isinstance(x, (np.bool_,)):
        return bool(x)
    if isinstance(x, dict):
        return {str(k): to_json(v) for k, v in x.items()}
    if isinstance(x, (list, tuple)):
        return [to_json(v) for v in x]
    if isinstance(x, (int, float, str, bool)) or x is None:
        return x
    if isinstance(x, type):
        return x.__name__
    return repr(x)


def load_module(path):
    d = os.path.dirname(path)
    cwd = os.getcwd()
    os.chdir(d)  # the tests open data relative to their directory
    sys.path.insert(0, d)
    try:
        spec = importlib.util.spec_from_file_location(os.path.basename(path)[:-3] + "_" + str(abs(hash(path))), path)
        m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
    finally:
        sys.path.pop(0)
        os.chdir(cwd)
    return m


def test_cases(path, wanted):
    """{function: [cases]} for each test function in `wanted`."""
    m = load_module(path)
    tree = ast.parse(open(path).read())
    out, skipped = {}, []
    for fn in tree.body:
        if not isinstance(fn, ast.FunctionDef) or fn.name not in wanted:
            continue
        for node in ast.walk(fn):
            if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "test_cases" for t in node.targets):
                src = ast.unparse(node.value)
                cwd = os.getcwd()
                os.chdir(os.path.dirname(path))
                # A case may use the student's value (a parameter of the test
                # function); those come out as None and the pages skip them.
                env = dict(vars(m))
                env.update({a.arg: None for a in fn.args.args})
                try:
                    cases = eval(src, env)
                    out[fn.name] = to_json(cases)
                except Exception as e:  # pickled support files we don't have
                    skipped.append({"function": fn.name, "reason": f"{type(e).__name__}: {e}"})
                finally:
                    os.chdir(cwd)
    return out, skipped, m


def write(name, data):
    with open(os.path.join(OUT, name + ".json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    print(name, os.path.getsize(os.path.join(OUT, name + ".json")), "bytes")


def assignment(name, rel, wanted, extra=lambda m: {}):
    path = os.path.join(SNIPPETS, rel)
    cases, skipped, m = test_cases(path, wanted)
    data = {"source": "vwulf/snippets src/main/python/" + rel, "tests": cases, "skipped": skipped}
    data.update(to_json(extra(m)))
    write(name, data)


W = "Files/home/jovyan/work/"

# V1: linear systems (Math for ML C1 W2) and eigenvectors (C1 W4).
assignment("linear_systems", "math_ml/lab1/" + W + "w2_unittest.py",
           {"test_matrix", "test_det_and_solution_scipy", "test_solution_elimination"})


def pagerank(m):
    P = np.array([[0, 0.75, 0.35, 0.25, 0.85], [0.15, 0, 0.35, 0.25, 0.05], [0.15, 0.15, 0, 0.25, 0.05],
                  [0.15, 0.05, 0.05, 0, 0.05], [0.55, 0.05, 0.25, 0.25, 0]])
    vals, vecs = np.linalg.eig(P)
    k = int(np.argmax(np.abs(vals)))
    v = np.real(vecs[:, k])
    return {"numpy": {"P": P, "eigenvalue": float(np.real(vals[k])), "stationary": v / v.sum()}}


assignment("eigen", "math_ml/week4/" + W + "w4_unittest.py",
           {"test_A_reflection_yaxis", "test_A_shear_x", "test_matrix", "test_check_eigenvector"}, pagerank)

# V2: optimisation of one variable with autodiff (C2 W1), linear regression by
# gradient descent (C2 W2), a two-layer network (C2 W3).
assignment("cost_min", "math_ml-2/week1/assignment1/" + W + "w1_unittest.py",
           {"test_load_and_convert_data", "test_f_of_omega", "test_L_of_omega_array", "test_dLdOmega_of_omega_array"},
           lambda m: {"data": {"prices_A": m.prices_A, "prices_B": m.prices_B}})


def tv(m):
    import pandas as pd
    adv = pd.read_csv(os.path.join(SNIPPETS, "math_ml-2/week2/assignment/" + W + "data/tvmarketing.csv"))
    return {"data": {"TV": adv["TV"].to_numpy(), "Sales": adv["Sales"].to_numpy()}}


assignment("linear_regression", "math_ml-2/week2/assignment/" + W + "w2_unittest.py",
           {"test_pred_numpy", "test_sklearn_fit", "test_sklearn_predict", "test_partial_derivatives", "test_gradient_descent"}, tv)

assignment("two_layer", "math_ml-2/week3/assignment/" + W + "w3_unittest.py",
           {"test_sigmoid", "test_forward_propagation", "test_compute_cost", "test_update_parameters", "test_predict"},
           lambda m: {"data": {"X": m.X, "Y": m.Y}})

# V3: logistic regression for sentiment (NLP C1 W1), with the Naive Bayes
# log-likelihood features of the C1 W2 lab as a dataset.


def bayes(m):
    import pandas as pd
    df = pd.read_csv(os.path.join(SNIPPETS, "nlp-1/week2/lab1/data/bayes_features.csv"))
    df = df.iloc[::4]  # every fourth of the 8,000 tweets, to keep the file small
    return {"data": {"positive": df["positive"].to_numpy(), "negative": df["negative"].to_numpy(),
                     "sentiment": df["sentiment"].to_numpy()}}


assignment("sentiment", "nlp-1/assignment1/w1_unittest.py", {"test_sigmoid", "test_gradientDescent"}, bayes)

# V4: continuous bag of words (NLP C2 W4).


def corpus(m):
    # The course's own preprocessing. Its vocabulary (5,778 words, the shape of
    # the grader's pickled weights) comes out only with nltk 3.5's
    # word_tokenize; later versions give 5,775. Run this with nltk==3.5 and the
    # "punkt" model.
    import re, nltk
    assert nltk.__version__ == "3.5", "export with nltk==3.5 to match the grader's vocabulary"
    text = open(os.path.join(SNIPPETS, "nlp-2/week4/assignment/" + W + "data/shakespeare.txt")).read()
    text = re.sub(r"[,!?;-]", ".", text)
    data = [ch.lower() for ch in nltk.word_tokenize(text) if ch.isalpha() or ch == "."]
    return {"data": {"vocab": sorted(set(data)), "tokens": data[:20000], "num_tokens": len(data)}}


def sample(a, count=64):
    """A large array as its shape, sum, sum of squares and `count` entries at
    evenly spaced flat positions: enough to pin it down, small enough to commit."""
    a = np.asarray(a, dtype=float)
    flat = a.ravel()
    idx = np.linspace(0, flat.size - 1, num=min(count, flat.size)).round().astype(int)
    return {"shape": list(a.shape), "sum": float(flat.sum()), "sumsq": float((flat * flat).sum()),
            "samples": [[int(i), float(flat[i])] for i in idx]}


def cbow_case(c):
    """The grader's gradient-descent cases carry whole pickled weight matrices
    (5,778 × 10); keep samples of them."""
    exp = c.get("expected", {})
    for k in ["W1", "W2", "b1", "b2"]:
        if k in exp:
            exp[k] = sample(exp[k])
    return c


_assignment = assignment


def assignment(name, rel, wanted, extra=lambda m: {}):
    if name != "cbow":
        return _assignment(name, rel, wanted, extra)
    path = os.path.join(SNIPPETS, rel)
    cases, skipped, m = test_cases(path, wanted)
    if "test_gradient_descent" in cases:
        cases["test_gradient_descent"] = [cbow_case(c) for c in cases["test_gradient_descent"]]
    data = {"source": "vwulf/snippets src/main/python/" + rel, "tests": cases, "skipped": skipped}
    data.update(to_json(extra(m)))
    write(name, data)


assignment("cbow", "nlp-2/week4/assignment/" + W + "w4_unittest.py",
           {"test_initialize_model", "test_softmax", "test_forward_prop", "test_back_prop", "test_gradient_descent"}, corpus)

# The two small CSV files the pages load with their own data frame.
import shutil
os.makedirs(os.path.join(OUT, "data"), exist_ok=True)
shutil.copy(os.path.join(SNIPPETS, "math_ml-2/week2/assignment/" + W + "data/tvmarketing.csv"), os.path.join(OUT, "data"))
shutil.copy(os.path.join(SNIPPETS, "math_ml-2/week1/assignment1/" + W + "data/prices.csv"), os.path.join(OUT, "data"))
