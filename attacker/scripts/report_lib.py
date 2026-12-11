"""Salida de resultados en dos formatos a partir de la misma estructura:

- terminal(): tablas alineadas y texto limpio para leer en pantalla.
- markdown(): el mismo contenido en Markdown, para guardar y pegar en la memoria.

Uso:
    d = Doc()
    d.h("Título")
    d.p("Un párrafo.")
    d.table(["Col A", "Col B"], [["1", "2"]])
    d.bullets(["uno", "dos"])
    print(d.terminal()); open("x.md", "w").write(d.markdown())
"""
import os
import shutil
import textwrap

COLOR = os.environ.get("COLOR", "0") == "1"
B, C, D, N = ("\033[1m", "\033[36m", "\033[2m", "\033[0m") if COLOR else ("", "", "", "")
MAX_CELL = 48


def _cut(text, n=MAX_CELL):
    text = " ".join(str(text).split())
    return text if len(text) <= n else text[: n - 1] + "…"


class Doc:
    def __init__(self):
        self.items = []

    def h(self, text, level=2):
        self.items.append(("h", level, text))

    def p(self, text):
        self.items.append(("p", text))

    def table(self, headers, rows):
        self.items.append(("t", headers, [[str(c) for c in r] for r in rows]))

    def bullets(self, items):
        self.items.append(("b", list(items)))

    # ---------------------------------------------------------------- Markdown
    def markdown(self):
        out = []
        for it in self.items:
            if it[0] == "h":
                out.append("#" * it[1] + " " + it[2])
            elif it[0] == "p":
                out.append(it[1])
            elif it[0] == "b":
                out.append("\n".join(f"- {x}" for x in it[1]))
            elif it[0] == "t":
                hd, rows = it[1], it[2]
                out.append("| " + " | ".join(hd) + " |\n|" + "|".join("---" for _ in hd) + "|\n" +
                           "\n".join("| " + " | ".join(c.replace("|", "\\|") for c in r) + " |" for r in rows))
            out.append("")
        return "\n".join(out)

    # ---------------------------------------------------------------- terminal
    def terminal(self):
        width = min(shutil.get_terminal_size((110, 24)).columns, 140)
        out = []
        for it in self.items:
            if it[0] == "h":
                if it[1] <= 1:
                    out.append(f"{B}{C}{it[2]}{N}\n{C}{'═' * min(len(it[2]), width)}{N}")
                else:
                    out.append(f"{B}{C}▸ {it[2]}{N}")
                    continue
            elif it[0] == "p":
                out.append(textwrap.fill(it[1].replace("`", ""), width, initial_indent="  ", subsequent_indent="  "))
            elif it[0] == "b":
                for x in it[1]:
                    out.append(textwrap.fill(x.replace("`", ""), width, initial_indent="  • ", subsequent_indent="    "))
            elif it[0] == "t":
                hd = it[1]
                rows = [[_cut(c) for c in r] for r in it[2]]
                w = [max(len(hd[i]), *(len(r[i]) for r in rows)) if rows else len(hd[i]) for i in range(len(hd))]
                line = lambda cells: "  " + "  ".join(c.ljust(w[i]) for i, c in enumerate(cells))
                out.append(f"{B}{line(hd)}{N}")
                out.append(f"{D}  " + "  ".join("─" * x for x in w) + N)
                out.extend(line(r) for r in rows)
                if not rows:
                    out.append("  (sin datos)")
            out.append("")
        return "\n".join(out)
