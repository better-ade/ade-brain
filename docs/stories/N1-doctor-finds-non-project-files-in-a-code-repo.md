# N1: `bin/doctor` finds files that do not belong in a project's code repo

Status: **Draft, blocked on ADR 0010 approval** (owner approved the idea, 2026-11-30). Risk: **medium** (read-only, but it
opens files to classify them and must never print them). Verification: `bash tests/run.sh` (docs/architecture.md).

## Today
A client's code repo held proposals, agreements and compliance documents. Nothing noticed until a person looked at a diff;
the files were tracked and pushed.

## The change
`bin/doctor` WARNs, per Code-row checkout in the hub's `ACCESS.md`, for each tracked file that is not project material:
- **By name or extension**: `pdf`, `docx`, `pptx`, `xlsx`, or a name containing `nda`, `proposal`, `agreement`, `policy`,
  `contract`.
- **By content where it can**: `pdftotext` for a PDF, `unzip -p` for the text of a docx, a text grep for words such as
  "confidential" and "non-disclosure". Without the tool it falls back to the name and says so.
- Output is `WARN  non-project file  <repo>/<path>  (<reason>)`: the path and a reason only, never a word of the content.
- A path listed in the repo's `.ade/context/` allow file (`non-project-ok`) is skipped; the doctor exits as for any WARN.

## Acceptance criteria (`tests/test_doctor.sh`)
1. **doc_by_extension**: a tracked `.docx` in a Code-row repo gives a WARN with the path and "document".
2. **name_match**: a tracked `nda-draft.txt` gives a WARN with "name".
3. **content_match**: a tracked `notes.txt` containing "non-disclosure" gives a WARN with "content", and the output has no
   line of the file.
4. **no_tool_falls_back**: with `pdftotext` absent a `.pdf` is warned by extension, with "content not checked".
5. **clean_repo_quiet**: a repo with source and `docs/*.md` gives no such WARN.
6. **allow_file_skips**: a path in `non-project-ok` is not reported.

## Out of scope
Moving or deleting files; scanning history; secrets (gitleaks does that).

Source: field report 2026-11-30, item 4(a). Blocked on ADR 0010.
