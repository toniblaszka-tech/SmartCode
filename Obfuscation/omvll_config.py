"""What O-MVLL may change in our own code (used by the obfuscation probe only).

Level (first line of Obfuscation/level.txt): 1 arithmetic, 2 also flattened control flow, 3 also strings.
Async functions keep their control flow: Swift splits them into parts that must stay in their exact form.
"""
import atexit, os, re
from functools import lru_cache

import omvll

HERE = os.path.dirname(os.path.abspath(__file__))
LEVEL = int(open(os.path.join(HERE, "level.txt")).read().strip())
OWN = re.compile(r"^\$s(12SmartCodeKit|9SmartCode)")
# async functions, their parts, witnesses, metadata accessors, one-time initialisers and outlined copies
DELICATE = re.compile(r"Ya|T[QY]\d*_$|T[uUWwm]$|W[A-Za-z]{1,2}$|M[a-z]$|Wz$|W[OZ][a-z]?$|TR$|vau$")
count = {"arithmetic": set(), "flatten": set(), "strings": set()}


def own(f):
    return bool(OWN.match(f.name))


class Config(omvll.ObfuscationConfig):
    def __init__(self):
        super().__init__()

    def obfuscate_arithmetic(self, mod, fun):
        if LEVEL < 1 or not own(fun) or fun.nb_instructions > 4000:
            return False
        count["arithmetic"].add(fun.name)
        return True

    def flatten_cfg(self, mod, fun):
        if LEVEL < 2 or not own(fun) or DELICATE.search(fun.name) or not 20 < fun.nb_instructions < 1500:
            return False
        count["flatten"].add(fun.name)
        return True

    def obfuscate_string(self, mod, fun, text):
        if LEVEL < 3 or not own(fun) or DELICATE.search(fun.name) or len(text) < 16:
            return False
        count["strings"].add((fun.name, bytes(text)))
        return True


@atexit.register
def report():
    write()


def write():
    if any(count.values()):
        with open(f"/tmp/omvll-count-{os.getpid()}.txt", "w") as f:
            f.write(" ".join(f"{k}={len(v)}" for k, v in count.items()) + "\n")


@lru_cache(maxsize=1)
def omvll_get_config():
    return Config()
