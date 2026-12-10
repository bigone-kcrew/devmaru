# Office files — convert, render, recalculate

Read this to turn Office files into PDF or images, to open legacy `.doc` / `.ppt` / `.odt` files, or to recalculate an `.xlsx`. Reading text out of `.pptx` / `.docx` / `.xlsx` is already done by `kordoc-api parse` and the markitdown MCP; `.hwp` / `.hwpx` stay with Kordoc.

The image has LibreOffice (`soffice`, 26.2.x) with Writer, Impress and Calc, and the Korean fonts Noto CJK and Nanum. Check: `soffice --headless --version` and `fc-list :lang=ko family | grep -E 'Noto Sans CJK KR|Nanum'`.

```bash
soffice --headless --convert-to pdf --outdir out/ deck.pptx     # also docx, xlsx → pdf
soffice --headless --convert-to png --outdir out/ deck.pptx     # one PNG: the first slide only
soffice --headless --convert-to docx --outdir out/ old.doc      # legacy → OOXML (.ppt → pptx, .xls → xlsx, .odt → docx)
soffice --headless --convert-to csv --outdir out/ book.xlsx     # first sheet as text, to check values
```

- Pass `--outdir`; without it the output lands in the current directory. An existing output file is overwritten.
- Fonts that are not installed (for example Malgun Gothic) are substituted, so line breaks and page counts can differ from Word or PowerPoint. Look at the PDF before you trust the layout.
- Parallel jobs: two `soffice` runs that share one profile collide (measured: the second exits with 1 and writes nothing). Give each job its own profile: `soffice -env:UserInstallation=file:///tmp/lo-$$ --headless --convert-to ...`.
- Recalculate formulas: by default LibreOffice keeps the cached values of an `.xlsx` (measured: a `=SUM` cached as 0 stays 0 in the CSV). To force a recalculation use a profile with `OOXMLRecalcMode` set to 0 (always):

```bash
P=/tmp/lo-recalc; mkdir -p $P/user
cat > $P/user/registrymodifications.xcu <<'XCU'
<?xml version="1.0" encoding="UTF-8"?>
<oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
<item oor:path="/org.openoffice.Office.Calc/Formula/Load"><prop oor:name="OOXMLRecalcMode" oor:op="fuse"><value>0</value></prop></item>
</oor:items>
XCU
soffice -env:UserInstallation=file://$P --headless --convert-to xlsx --outdir out/ book.xlsx   # saved with fresh values
```
