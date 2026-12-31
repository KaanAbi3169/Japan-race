#!/usr/bin/env python3
"""Prepares the headless stand-in (NOT Roblox Studio): writes plain Luau modules that the `luau` CLI can run.

  Api.luau   classes, members, argument types and enum items, parsed from .tools/globalTypes.d.luau,
             plus defaults / read-only / not scriptable from api_facts.json
  Tree.luau  instance tree of the place: rojo sourcemap + properties of default.project.json
  src/**     every game module wrapped in a function that receives the Roblox globals. Line numbers stay the same.
             The CLI cannot give the `vector` type Roblox' members, so `a.Unit`, `a:Dot(b)` become `__v(a, "Unit")` ...

Usage: build.py [--root REPOSITORY] [--out DIRECTORY]
"""
import argparse, json, pathlib, re, subprocess

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parent.parent
args = argparse.ArgumentParser()
args.add_argument("--root", type=pathlib.Path, default=REPO)
args.add_argument("--out", type=pathlib.Path, default=REPO / "build/headless/main")
args = args.parse_args()
ROOT, OUT = args.root.resolve(), args.out.resolve()
OUT.mkdir(parents=True, exist_ok=True)


def lua(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return re.sub(r"\\u([0-9a-f]{4})", r"\\u{\1}", json.dumps(v, ensure_ascii=False))
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    return "{" + ",".join(f"[{json.dumps(k)}]={lua(x)}" for k, x in v.items()) + "}"


# ---- type definitions -------------------------------------------------------------------------
TOKEN = re.compile(r'\s*(->|\.\.\.|"[^"]*"|\w+|[^\s\w])')


class Types:
    """Type expressions: "name" | ["?", t] | ["|", t...] | ["[]", t] | ["...", t]; tables and functions are not looked into."""

    def __init__(self, text):
        self.t, self.i = TOKEN.findall(text), 0

    def peek(self, k=0):
        return self.t[self.i + k] if self.i + k < len(self.t) else ""

    def next(self):
        self.i += 1
        return self.t[self.i - 1]

    def type(self):
        parts = [self.postfix()]
        while self.peek() in ("|", "&"):
            self.next()
            parts.append(self.postfix())
        if len(parts) == 1:
            return parts[0]
        return "function" if all(p == "function" for p in parts) else ["|", *parts]

    def postfix(self):
        t = self.primary()
        while self.peek() == "?":
            self.next()
            t = ["?", t]
        return t

    def skip(self, close):
        depth = 1
        opening = {"}": "{", ")": "(", ">": "<"}[close]
        while depth:
            x = self.next()
            depth += (x == opening) - (x == close)

    def primary(self):
        x = self.next()
        if x == "...":
            return ["...", self.type()]
        if x == "{":
            if self.peek() in ("[", "}") or self.peek(1) == ":":
                self.skip("}")
                return "table"
            t = self.type()
            assert self.next() == "}", self.t
            return ["[]", t]
        if x == "(":
            self.i -= 1
            items = self.params()
            if self.peek() == "->":
                self.next()
                self.type()
                return "function"
            return items[0] if len(items) == 1 else ["...", "any"]
        if x.startswith('"'):
            return "string"
        if self.peek() == "<":
            self.next()
            self.skip(">")
        if self.peek() == "..." and self.peek(1) != ":":
            self.next()
            return ["...", "any"]
        return x

    def params(self):
        assert self.next() == "(", self.t
        out = []
        while self.peek() != ")":
            if self.peek() == "..." and self.peek(1) == ":":
                self.next(), self.next()
                out.append(["...", self.type()])
                if self.peek() == ",":
                    self.next()
                continue
            if self.peek(1) == ":":
                self.next(), self.next()
            out.append(self.type())
            if self.peek() == ",":
                self.next()
        self.next()
        return out


def signature(text):
    return Types(text).params()


def overloads(text):
    """Splits `((..) -> A) & ((..) -> B)` into its functions, without the outer brackets."""
    parts, depth, at = [], 0, 0
    for i, c in enumerate(text):
        depth += (c in "({") - (c in ")}")
        if c == "&" and depth == 0:
            parts.append(text[at:i])
            at = i + 1
    parts.append(text[at:])
    return [p.strip()[1:-1] if p.strip().startswith("((") or p.strip().startswith("(<") else p.strip() for p in parts]


text = (REPO / ".tools/globalTypes.d.luau").read_text()
meta = json.loads(re.match(r"--#METADATA#(.*)", text).group(1))
facts = json.loads((HERE / "api_facts.json").read_text())
TYPES, ENUMS, STATICS = {}, {}, {}
for m in re.finditer(r"^declare extern type (\w+)(?: extends (\w+))? with(.*?)\bend$", text, re.M | re.S):
    name, parent, body = m.groups()
    if parent == "EnumItem":
        continue
    if parent == "Enum":
        ENUMS[name[4:-9]] = re.findall(r"^\t(\w+): Enum", body, re.M)
        continue
    TYPES[name] = [parent, body]
declares = dict(re.findall(r"^declare (\w+): \{\n(.*?)^\}", text, re.M | re.S))


def members(body):
    out, deprecated = {"p": {}, "e": [], "m": {}, "d": []}, False
    for line in body.split("\n"):
        line = line.strip()
        if line.startswith("@"):
            deprecated = True
            line = re.sub(r"^@(\w+|\[.*?\}?\])\s*", "", line)
            if not line:
                continue
        f = re.match(r"function (\w+)\(self(?:, )?(.*)$", line)
        p = re.match(r"(\w+): (.*)$", line)
        if deprecated and (f or p):
            out["d"].append((f or p).group(1))
        elif f:
            out["m"].setdefault(f.group(1), []).append(signature("(" + f.group(2)))
        elif p and p.group(2).startswith("RBXScriptSignal"):
            out["e"].append(p.group(1))
        elif p:
            out["p"][p.group(1)] = Types(p.group(2)).type()
        deprecated = False
    return out


full = set()
for name in facts["classes"]:
    while name:
        full.add(name)
        name = TYPES[name][0]
CLASSES, VALUES = {}, {}
for name, (parent, body) in TYPES.items():
    root = name
    while TYPES.get(root, [None])[0]:
        root = TYPES[root][0]
    if root == "Object" and name in full:
        CLASSES[name] = {"parent": parent, **members(body), "facts": facts["classes"].get(name)}
    elif root == "Object":
        CLASSES[name] = {"parent": parent}
    else:
        VALUES[name] = members(body)
# nil removes an attribute, although the definitions say `any`.
CLASSES["Instance"]["m"]["SetAttribute"][0][1] = ["?", "any"]
for name, body in declares.items():
    if name in ("debug", "utf8"):
        continue
    entry = STATICS[name] = {}
    for line in body.split("\n"):
        m = re.match(r"\s*(\w+): (.*?),?$", line)
        if m:
            what = m.group(2)
            # Overloads: split "((..) -> A) & ((..) -> B)" at the top level
            entry[m.group(1)] = [signature(re.sub(r"^.*?\(", "(", part, count=1) if part.startswith("<") else part)
                                 for part in overloads(what)] if "->" in what else True


result = re.search(r"^export type RaycastResult<.*?> = \{\n(.*?)^\}", text, re.M | re.S).group(1)
VALUES["RaycastResult"] = members(result.replace(": T,", ": BasePart,").replace(",\n", "\n"))


def write(name, body):
    path = OUT / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_text() != body:
        path.write_text(body)


write("Api.luau", "return {\n" + ",\n".join(
    [f"{key} = {{\n" + ",\n".join(f"[{json.dumps(k)}]={lua(v)}" for k, v in table.items()) + "}"
     for key, table in [("classes", CLASSES), ("values", VALUES), ("statics", STATICS), ("enums", ENUMS),
                        ("enumValues", facts["enumValues"])]]
    + ["creatable = " + lua({k: True for k in meta["CREATABLE_INSTANCES"]}),
       "services = " + lua({k: True for k in meta["SERVICES"]})]) + "\n}\n")

# ---- place tree -------------------------------------------------------------------------------
sourcemap = json.loads(subprocess.run(["rojo", "sourcemap", "default.project.json"], cwd=ROOT, check=True,
                                      capture_output=True, text=True).stdout)
project = json.loads((ROOT / "default.project.json").read_text())["tree"]
files = []


def convert(node):
    out = {"name": node["name"], "class": node["className"], "children": [convert(c) for c in node.get("children", [])]}
    for f in node.get("filePaths", []):
        if f.endswith(".luau"):
            out["file"] = f
            files.append(f)
    return out


def merge(node, spec):
    if "$properties" in spec:
        node["props"] = spec["$properties"]
    for key, child in spec.items():
        if not key.startswith("$"):
            found = next((c for c in node["children"] if c["name"] == key), None)
            if not found and "$className" in child:
                found = {"name": key, "class": child["$className"], "children": []}
                node["children"].append(found)
            if found:
                merge(found, child)


tree = convert(sourcemap)
merge(tree, project)
write("Tree.luau", "return " + lua(tree) + "\n")

# ---- game modules -----------------------------------------------------------------------------
FIELDS = {"Magnitude", "Unit"}
METHODS = {n for n in VALUES["Vector3"]["m"] if not n.startswith("__")}
LEX = re.compile(r"--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]|\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|"
                 r"`(?:\\.|[^`\\])*`|\s+|[A-Za-z_]\w*|\.\.\.?|::|\d[\w.]*|.", re.S)
KEYWORDS = set("and break do else elseif end for function if in local not or repeat return then until while".split())
OPEN = {")": "(", "]": "[", "}": "{"}


def rewrite(source):
    t = [m.group(0) for m in LEX.finditer(source)]

    def step(i, d):
        i += d
        while 0 <= i < len(t) and (t[i].isspace() or t[i].startswith("--") or t[i] == ""):
            i += d
        return i

    def match(i, d):  # index of the partner bracket
        a, b, depth = (t[i], {v: k for k, v in OPEN.items()}[t[i]], 0) if d > 0 else (t[i], OPEN[t[i]], 0)
        while True:
            depth += (t[i] == a) - (t[i] == b)
            if depth == 0:
                return i
            i += d

    def start(i):  # first token of the suffixed expression that ends at i
        while True:
            if t[i] in OPEN:
                i = match(i, -1)
                before = step(i, -1)
                if before >= 0 and (t[before] in OPEN or (re.match(r"\w", t[before]) and t[before] not in KEYWORDS)):
                    i = before
                    continue
                return i
            before = step(i, -1)
            if before >= 0 and t[before] in (".", ":"):
                i = step(before, -1)
                continue
            return i

    i = 0
    while i < len(t):
        if t[i] in (".", ":"):
            n = step(i, 1)
            after = step(n, 1)
            called = t[i] == ":" and after < len(t) and t[after] == "(" and t[n] in METHODS
            if called or (t[i] == "." and t[n] in FIELDS):
                begin = start(step(i, -1))
                if called:
                    t[after] = "" if t[step(after, 1)] == ")" else ","
                    t[i], t[n] = ",", f'"{t[n]}"'
                else:
                    t[i], t[n:n + 1] = ",", [f'"{t[n]}"', ")"]
                t[begin:begin] = ["__vc" if called else "__v", "("]
                i += 2
        i += 1
    return "".join(t)


GLOBALS = ["script", "require", "game", "workspace", "Enum", "task", "typeof", "type", "os", "print", "warn", "shared",
           "wait", "spawn", "delay", "tick", "time", "__v", "__vc"]
names = GLOBALS + sorted(set(STATICS) - {"task", "Enum"})


# `init.luau` has a meaning for the luau CLI as well, so the generated copy gets another name.
def place_of(f):
    return re.sub(r"\binit\.luau$", "init_.luau", f)


head = "return function(" + ", ".join(names) + ") "
for f in files:
    # The first line stays the first line, the wrapper ends after the last one.
    write(place_of(f), head + rewrite((ROOT / f).read_text()) + "\nend\n")

rig = pathlib.Path(__import__("os").path.relpath(HERE, OUT)).as_posix()
write("main.luau", "local files = {\n" + "".join(f'["{f}"] = require("./{place_of(f)[:-5]}"),\n' for f in files) + "}\n"
      + f'require("{rig}/smoke")({{ api = require("./Api"), tree = require("./Tree"), files = files, '
      + f'globals = {lua(names)} }}, ...)\n')
