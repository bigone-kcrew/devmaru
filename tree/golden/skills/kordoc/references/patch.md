# Kordoc — patching and copying a sample's form

Read this before editing an existing HWP/HWPX or when the user hands over a sample document and wants new content in the same form.

## Patch existing HWP/HWPX

Use the helper:

```text
kordoc-api patch <file> --markdown <markdown-file> -o <output.hwp|output.hwpx> [--options <options.json>]
kordoc-api patch-native <file> --markdown <markdown-file> -o <output.hwp|output.hwpx> [--no-structure]
```

`patch-native` also adds or deletes paragraphs to follow the edited Markdown (HWPX). Add `--no-structure` to apply text edits only and keep the document skeleton fixed.

Fall back to the central REST endpoint only when the helper cannot express the request:

```text
POST /v1/document/patch
```

Keep the original document and write changes to a new output.

After patching HWPX, validate the result.

### Add a memo (API 1.12.0+)

Attach a Hancom "insert memo" to an anchor text without touching the body or the form:

```bash
kordoc-api memo document.hwpx --anchor "예산 총액" --text "근거 확인 필요" -o memo.hwpx
```

- The anchor is the body text as it reads in the Markdown, inside one paragraph. `--occurrence <n>` (0-based) picks one when the anchor appears several times; `--author` sets the author (default `kordoc`). Line breaks in `--text` become paragraphs inside the memo.
- The input may be HWPX or HWP 5; an HWP 5 file is converted to HWPX first, and the output is always `.hwpx`.
- Validate the result with `kordoc-api validate`. To read memos back, parse with `--memos true`.

### Convert HWP to HWPX (API 1.12.0+)

```bash
kordoc-api convert-hwpx document.hwp -o document.hwpx
```

HWP 5.x is converted keeping its form (fonts, character and paragraph styles); other inputs (such as HML) keep text and tables only, and the result says which mode was used. `--engine kordoc` (default) runs everywhere; `hancom` needs Hancom Office on Windows and is not available on the central Linux service. A protected HWP takes its open password only from `--password-env <VAR>` or `--password-file <path>`, never on the command line.

After converting, run `kordoc-api validate` on the output. A converted HWPX is the sample to use for `pack-build` or `--template`.

### Copy a sample's form

"Write ○○ in the same form as this document", "use this as the template": when the user hands over a sample HWPX/HWP and wants new content in it, do not use `generate-hwpx*` — it re-typesets with Kordoc's default form and the sample's logo, approval box, title box, fonts and spacing are lost. Edit the sample with `patch-native` instead:

```bash
kordoc-api parse sample.hwpx --layout-tables keep --keep-trailing-empty-cols true | jq -r .markdown > sample.md   # 1. read the sample
# 2. copy sample.md to new.md and rewrite only the content, keeping the skeleton
kordoc-api patch-native sample.hwpx --markdown new.md -o new.hwpx                                               # 3. apply with the sample's form
kordoc-api validate new.hwpx
kordoc-api render-native new.hwpx -o preview.png --pages 1                                                       # 4. look at each page
```

Rules for step 2:
- Keep big `<table>` blocks (cover, approval box), the title and image lines where they are and change only the text.
- Start each line with the same item mark as the sample (`□`, `ㅇ`, `-`, `※`, `1.`, `가.`) and keep the sample's `**bold**` places; the mark selects the sample's paragraph style.
- An HWPX sample may get more or fewer lines: a new line is cloned from the sample paragraph with the same mark (same indent, font, weight) and a deleted line is removed with its paragraph. Reordering blocks is not supported.
- Keep a table in the sample's notation (an HTML `<table>` stays HTML, do not turn it into a GFM table), change only cell text; rows can be added or removed.
- Do not invent personal names, document numbers or dates: write `○○○`. Masked `****` lines are deleted or replaced with new content.
- Read the "not applied" items in the result and compare the render with the sample before handing it over.
- An HWP (5.x) sample cannot get added or deleted paragraphs: keep the line count, or use a sample saved as HWPX in Hancom.
