# Text processing

Lectern stores a reading position as a chapter index and a sentence index within that chapter.
Any other implementation that reads the same `progress.json` (for example a future Android app)
must turn a file into exactly the same chapters and sentences, or positions will point at the wrong
sentence. This document is the specification; the cases in [`Fixtures/text-processing`](../Fixtures/text-processing)
pin it down, and every implementation must pass all of them.

## Output

A book is a list of **chapters**. A chapter has an optional title and a list of **blocks**. A block has
a kind and a list of **sentences**:

| Kind | Sentences | Read aloud |
| --- | --- | --- |
| `heading` | the heading text, split as below | yes |
| `paragraph` | split as below | yes |
| `code` | none | no |
| `table` | none | no |

A chapter's sentence index counts the sentences of all its blocks in order. Chapters without any
sentence are dropped (EPUB). Code and table blocks are kept so a reader can show the gap and a player
can announce it.

## Book identity

A book's id is the lowercase hex SHA-256 of the file's bytes.

## Shared rules

**Wide characters** are code points in U+2E80–U+9FFF, U+F900–U+FAFF, U+FE30–U+FE4F, U+FF00–U+FFEF
and U+20000–U+2FFFF.

**Paragraph normalization** turns the raw text of a block into one line:

1. Split on line breaks. Trim each line's whitespace (including U+3000) and drop empty lines.
2. Join the lines: with nothing between them when the last character of the text so far and the first
   character of the next line are both wide, otherwise with one space.
3. Collapse every run of whitespace into one space.

**Sentence splitting** walks the normalized paragraph one character (grapheme) at a time, keeping a
bracket depth:

- Opening brackets `「『（(【〔［[` raise the depth; closing brackets `」』）)】〕］]` lower it (never below 0).
- A **terminator** is one of `。！？!?`; a full-width period `．` unless both neighbours are digits;
  or an ASCII `.` that is followed (after any closing quotes, closing brackets or more periods) by
  whitespace or the end, and is not preceded by an abbreviation (`mr mrs ms dr prof sr jr st vs etc
  e.g i.e a.m p.m no fig vol p pp`, compared case-insensitively) or by a single ASCII capital letter.
  The word before the period is the run of letters and periods directly before it.
- At a terminator, the following run of terminators, `.`, `．`, closing quotes `"”’'»` and closing
  brackets (which lower the depth) belongs to the same sentence.
- The sentence ends there if the depth is 0, or if it is already 200 characters or longer (the depth
  is then reset to 0).
- Each sentence is trimmed of spaces. A sentence with no letter or number (Unicode categories L and N)
  is dropped.

When the reader shows a paragraph, it joins the sentences with one space after a sentence that ends in
a non-wide character, and with nothing otherwise.

**Language** is `ja` when at least a tenth of the first 2,000 non-whitespace characters of the book's
sentences are wide, `en` otherwise. An EPUB's declared `dc:language` takes precedence (its primary subtag).

## EPUB

- Chapters follow the spine (`itemref` without `linear="no"`). Encrypted books other than font
  obfuscation are rejected.
- A chapter's title is the text of the first table-of-contents entry (EPUB 3 navigation document,
  else the NCX) pointing into that document, else the text of its first heading block, else none.
- Inside `<body>`:
  - `rt`, `rp`, `script`, `style`, `head`, `title`, `svg`, `math` and `noscript` are skipped with their content.
  - `pre` becomes a `code` block and `table` a `table` block; their content is skipped.
  - `h1`–`h6` end the current block and start a `heading` block, which ends with the element.
  - `p div li ul ol dl dt dd blockquote section article aside header footer nav figure figcaption hr
    body main address caption` end the current block at their start and at their end.
  - `br` is a line break.
  - Text (including whitespace-only text between inline elements) is appended to the current block.
- A block's text is normalized and split as above; blocks without sentences are dropped.

## Markdown

Line breaks are normalized to `\n`, and HTML comments are removed first. A YAML front matter between
`---` lines at the very top is skipped; its `title` and `author`/`authors` fields (a string, a `[a, b]`
list or `- item` lines) give the book's title and authors.

Lines are read in order:

- A line starting (after spaces) with ```` ``` ```` or `~~~` starts a fenced code block that runs to the
  next line starting with the same marker: one `code` block.
- A blank line ends the current paragraph.
- An ATX heading (`#` to `######`, up to three spaces of indent, optional closing `#`s): levels 1 and 2
  start a new chapter titled with the cleaned heading text (the previous chapter is kept if it has
  blocks). Every heading also becomes a `heading` block. The first level-1 heading is the book's title
  when the front matter has none.
- A thematic break (three or more `-`, `*` or `_`) ends the paragraph and is skipped.
- A line containing `|` followed by a delimiter row (`|---|:---:|`) starts a table that runs until a
  blank line or a line without `|`: one `table` block.
- A footnote definition `[^x]: text` becomes its own paragraph with the text.
- A link reference definition `[x]: url` is skipped.
- Blockquote markers `>` are removed; a line that is empty after them ends the paragraph.
- A list item (`-`, `*`, `+`, `1.` or `1)`, with an optional task box `[ ]`/`[x]`) starts a new paragraph
  with the item's text.
- Any other line is added to the current paragraph.

Setext headings and indented code blocks are not recognized; they are read as paragraphs.

A paragraph's lines are joined with `\n`, cleaned, normalized and split. Cleaning, in order:

1. Remove images `![alt](url)` and footnote references `[^x]`.
2. Replace links `[text](url)` and `[text][ref]` with their text.
3. Remove autolinks `<https://…>` and bare `http(s)://` URLs.
4. Remove `<rt>…</rt>` and `<rp>…</rp>` with their content, then any other HTML tag.
5. Replace inline code with its content.
6. Remove `**`, `__`, `~~` and `*`; remove `_` that is not between letters or digits.
7. Unescape backslash escapes, then decode `&amp; &lt; &gt; &quot; &apos; &nbsp;` and numeric references.

## Plain text

Text is decoded as UTF-8 (a BOM is dropped), UTF-16 with a BOM, Shift_JIS, EUC-JP, then Latin-1.

**Aozora Bunko files**: if a line of ten or more `-` appears within the first 30 lines and another
within the 60 lines after it, the non-empty lines before the first give the title (the first) and the
author (the last, if there are two or more), and everything up to the second line of dashes is
skipped. Everything from a line starting with `底本：` is also skipped. In every line, ruby `《…》`,
the ruby marker `｜` and notes `［＃…］` are removed.

Lines then form paragraphs. A paragraph ends at a blank line, before a line starting with U+3000 or
`「『（`, and after a line whose last non-space character is one of `。！？」』）`. The book is a single
chapter without a title.
