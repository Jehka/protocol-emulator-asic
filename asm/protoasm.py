#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Assembler for the protocol engine. Syntax and encodings: docs/isa.md

usage: protoasm.py prog.pasm [-D NAME=VALUE ...]     prints a hex listing
"""
import ast, operator, re, sys

CONDS = {"always": 0, "djnz": 1, "timeout": 2, "txempty": 3, "high": 4, "low": 5, "bit": 6, "txne": 7,
         "obit": 0}  # obit shares code 0 with always, told apart by bit 7
WAITS = {"low": 0, "high": 1, "fall": 2, "rise": 3}
OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.FloorDiv: operator.floordiv}


class AsmError(Exception):
    pass


def _eval(text, names):
    def go(n):
        if isinstance(n, ast.Constant) and type(n.value) is int:
            return n.value
        if isinstance(n, ast.Name):
            if n.id in names:
                return names[n.id]
            raise AsmError(f"unknown name '{n.id}'")
        if isinstance(n, ast.BinOp) and type(n.op) in OPS:
            return OPS[type(n.op)](go(n.left), go(n.right))
        raise AsmError(f"bad expression '{text}'")
    try:
        return go(ast.parse(text, mode="eval").body)
    except SyntaxError:
        raise AsmError(f"bad expression '{text}'")


def assemble(src, defines=None):
    names, labels, lines = {}, {}, []
    defines = dict(defines or {})
    for no, raw in enumerate(src.splitlines(), 1):
        line = raw.split(";")[0].strip()
        if not line:
            continue
        try:
            if line.startswith(".equ"):
                _, name, expr = line.split(None, 2)
                names[name] = defines.pop(name) if name in defines else _eval(expr, names)
                continue
            m = re.match(r"(\w+):\s*(.*)", line)
            if m:
                if m[1] in labels:
                    raise AsmError(f"duplicate label '{m[1]}'")
                labels[m[1]] = len(lines)
                line = m[2]
            if line:
                lines.append((no, line))
        except AsmError as e:
            raise AsmError(f"line {no}: {e}") from None
    if defines:
        raise AsmError(f"no .equ for {', '.join(defines)}")
    if len(lines) > 64:
        raise AsmError(f"program is {len(lines)} instructions, limit is 64")
    out = []
    for no, line in lines:
        try:
            out.append(_encode(line, names, labels))
        except AsmError as e:
            raise AsmError(f"line {no}: {e}") from None
    return out


def _encode(line, names, labels):
    def num(t, lo, hi, what):
        v = _eval(t, names)
        if not lo <= v <= hi:
            raise AsmError(f"{what} {v} out of range {lo}..{hi}")
        return v
    pin = lambda t: num(t, 0, 7, "pin")
    parts = line.split(None, 1)
    op, rest = parts[0].lower(), parts[1] if len(parts) > 1 else ""
    args = [a.strip() for a in rest.split(",")] if rest else []

    def pop_kw(key):                      # trailing "key value" argument
        for i, a in enumerate(args):
            if a.split(None, 1)[0] == key and len(a.split(None, 1)) == 2:
                return args.pop(i).split(None, 1)[1]
        return None

    def want(*n):
        if len(args) not in n:
            raise AsmError(f"'{op}' takes {' or '.join(map(str, n))} arguments")

    if op in ("set", "dir"):              # set pin val[, pin val][, delay n]
        d = pop_kw("delay")
        want(1, 2)
        pv = []
        for a in args:
            f = a.split()
            if len(f) != 2:
                raise AsmError("expected 'pin value'")
            pv.append((pin(f[0]), num(f[1], 0, 1, "value")))
        (a, av), (b, bv) = pv[0], pv[-1]
        return ((op == "dir") << 13) | a << 10 | av << 9 | b << 6 | bv << 5 | (num(d, 0, 31, "delay") if d else 0)
    if op == "wait":                      # wait pin low|high|fall|rise[, timeout n]
        t = pop_kw("timeout")
        want(1)
        f = args[0].split()
        if len(f) != 2 or f[1] not in WAITS:
            raise AsmError("expected 'pin low|high|fall|rise'")
        return 2 << 13 | pin(f[0]) << 10 | WAITS[f[1]] << 8 | (num(t, 1, 255, "timeout") if t else 0)
    if op == "delay":
        want(1)
        return 3 << 13 | num(args[0], 1, 8191, "delay")
    if op in ("out", "in"):               # out|in pin msb|lsb[, od][, side pin val][, delay n]
        d, s = pop_kw("delay"), pop_kw("side")
        od = "od" in args
        if od:
            args.remove("od")
            if op == "in":
                raise AsmError("'od' only applies to out")
        want(1)
        f = args[0].split()
        if len(f) != 2 or f[1] not in ("msb", "lsb"):
            raise AsmError("expected 'pin msb|lsb'")
        w = 4 << 13 | (op == "in") << 12 | (f[1] == "lsb") << 11 | pin(f[0]) << 8 | od << 2
        if s:
            g = s.split()
            if len(g) != 2:
                raise AsmError("expected 'side pin value'")
            w |= pin(g[0]) << 5 | num(g[1], 0, 1, "value") << 4 | 1 << 3
        return w | (num(d, 0, 3, "delay") if d else 0)
    if op == "jmp":                       # jmp [cond [pin],] label
        want(1, 2)
        if args[-1] not in labels:
            raise AsmError(f"unknown label '{args[-1]}'")
        c = args[0].split() if len(args) == 2 else ["always"]
        if c[0] not in CONDS or (len(c) == 2) != (c[0] in ("high", "low")):
            raise AsmError(f"bad condition '{args[0]}'")
        return 5 << 13 | CONDS[c[0]] << 10 | (pin(c[1]) if len(c) == 2 else c[0] == "obit") << 7 | labels[args[-1]]
    if op in ("ldc", "ldo"):
        want(1)
        return 7 << 13 | (3 if op == "ldc" else 5) << 10 | num(args[0], 0, 255, "value")
    plain = {"cap": 6 << 13, "halt": 7 << 13, "pull": 7 << 13 | 1 << 10,
             "push": 7 << 13 | 2 << 10, "sync": 7 << 13 | 4 << 10}
    if op in plain:
        want(0)
        return plain[op]
    raise AsmError(f"unknown instruction '{op}'")


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser(description="protocol engine assembler")
    ap.add_argument("file")
    ap.add_argument("-D", action="append", default=[], metavar="NAME=VALUE")
    a = ap.parse_args()
    try:
        words = assemble(open(a.file).read(), {k: int(v, 0) for k, v in (d.split("=") for d in a.D)})
    except AsmError as e:
        sys.exit(f"{a.file}: {e}")
    for i, w in enumerate(words):
        print(f"{i:02d}  {w:04x}")
    print(f"; {len(words)}/64 instructions", file=sys.stderr)
