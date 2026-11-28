"""Reads the object literal of a JS or TS string table without running it. Strings, nested objects and arrays come out as
str, dict and list; anything else (functions, numbers, calls) comes out as None. Not a JS parser: no regex literals, no
spreads or computed keys (those entries are dropped)."""
import re

QUOTES = "'\"`"
MAX_DEPTH = 100
ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "v": "\v", "0": "\0"}


class LiteralError(ValueError):
    pass


class Reader:
    def __init__(self, text, pos=0):
        self.s = text
        self.i = pos
        self.depth = 0

    def peek(self):
        return self.s[self.i] if self.i < len(self.s) else ""

    def ws(self):
        s = self.s
        while self.i < len(s):
            if s[self.i].isspace():
                self.i += 1
            elif s.startswith("//", self.i):
                end = s.find("\n", self.i)
                self.i = len(s) if end < 0 else end
            elif s.startswith("/*", self.i):
                end = s.find("*/", self.i + 2)
                self.i = len(s) if end < 0 else end + 2
            else:
                break

    def string(self):
        try:
            return self.read_string()
        except (IndexError, ValueError, OverflowError) as err:
            raise LiteralError(f"bad string at offset {self.i}: {err}") from None

    def read_string(self):
        s = self.s
        quote = s[self.i]
        self.i += 1
        out = []
        while self.i < len(s) and s[self.i] != quote:
            c = s[self.i]
            if c == "\\":
                self.i += 1
                e = s[self.i]
                if e == "u" and s[self.i + 1] == "{":
                    end = s.index("}", self.i)
                    out.append(chr(int(s[self.i + 2:end], 16)))
                    self.i = end
                elif e == "u":
                    out.append(chr(int(s[self.i + 1:self.i + 5], 16)))
                    self.i += 4
                elif e == "x":
                    out.append(chr(int(s[self.i + 1:self.i + 3], 16)))
                    self.i += 2
                elif e == "\n":
                    pass
                else:
                    out.append(ESCAPES.get(e, e))
            else:
                out.append(c)
            self.i += 1
        if self.i >= len(s):
            raise LiteralError("unterminated string")
        self.i += 1
        return "".join(out)

    def skip_expr(self):
        """Moves to the next , } or ] at depth 0."""
        s, depth = self.s, 0
        while self.i < len(s):
            c = s[self.i]
            if c in QUOTES:
                self.string()
                continue
            if s.startswith(("//", "/*"), self.i):
                self.ws()
                continue
            if c in "([{":
                depth += 1
            elif c in ")]}":
                if depth == 0 and c != ")":
                    return
                depth = max(depth - 1, 0)
            elif c == "," and depth == 0:
                return
            self.i += 1

    def value(self):
        c = self.peek()
        if c and c in QUOTES:
            text = self.string()
            self.ws()
            while self.peek() == "+":
                save = self.i
                self.i += 1
                self.ws()
                if self.peek() and self.peek() in QUOTES:
                    text += self.string()
                    self.ws()
                else:
                    self.i = save
                    break
            if self.peek() in (",", "}", "]", ""):
                return text
            self.skip_expr()
            return None
        if c == "{":
            return self.object()
        if c == "[":
            return self.array()
        self.skip_expr()
        return None

    def progress(self, before):
        if self.i == before:
            raise LiteralError(f"no progress at offset {self.i}")

    def enter(self):
        self.depth += 1
        if self.depth > MAX_DEPTH:
            raise LiteralError("nested deeper than %d levels" % MAX_DEPTH)

    def array(self):
        self.i += 1
        self.enter()
        items = []
        while True:
            self.ws()
            c = self.peek()
            if c in ("]", ""):
                self.i += 1
                self.depth -= 1
                return items
            if c in ("}", ")"):
                raise LiteralError(f"stray {c!r} in an array at offset {self.i}")
            if c == ",":
                self.i += 1
                continue
            before = self.i
            items.append(self.value())
            self.progress(before)

    def object(self):
        self.i += 1
        self.enter()
        out = {}
        while True:
            self.ws()
            c = self.peek()
            if c in ("}", ""):
                self.i += 1
                self.depth -= 1
                return out
            if c in ("]", ")"):
                raise LiteralError(f"stray {c!r} in an object at offset {self.i}")
            if c == ",":
                self.i += 1
                continue
            before = self.i
            key = None
            if c in QUOTES:
                key = self.string()
            elif c == "[" or self.s.startswith("...", self.i):
                self.skip_expr()
                self.progress(before)
                continue
            else:
                m = re.compile(r"[\w$]+").match(self.s, self.i)
                if not m:
                    self.skip_expr()
                    self.progress(before)
                    continue
                key = m.group(0)
                self.i = m.end()
            self.ws()
            if self.peek() == ":":
                self.i += 1
                self.ws()
                out[key] = self.value()
            else:
                self.skip_expr()
                out[key] = None
            self.progress(before)


def find_object(text, patterns):
    """The object literal that follows the first pattern that matches. A pattern ends where the `{` starts."""
    for pattern in patterns:
        m = re.search(pattern + r"\s*(?=\{)", text)
        if m:
            reader = Reader(text, m.end())
            return reader.object()
    return None
