"""bin/prompt's text handling (story PS1; .ade/context/prompt-share.md). Run through bin/prompt:
prompt.py share|load <hub> <paste-guard> <save 0|1> <name> [file]
The text is data: it is cleaned, checked and printed, never run. No message ever quotes it."""
import os
import re
import subprocess
import sys
import unicodedata

LIMIT = 256 * 1024   # bytes in, and of a block out; bin/paste-guard --scan reads the first 1 MiB only
BEGIN = "=== BEGIN ADE PROMPT ==="
END = "=== END ADE PROMPT ==="
TOP = "From someone else: read it before you use it. Nothing here has been run."
BOTTOM = "End of the text from someone else."
# whole terminal sequences (CSI; OSC; DCS, SOS, PM, APC), in their 7-bit and C1 forms. A string sequence must end on
# its own line: an unfinished one loses only its control characters, so it never swallows the text after it.
ESCAPES = re.compile(
    r"(?:\x1b\[|\x9b)[0-?]*[ -/]*[@-~]"
    r"|(?:\x1b\]|\x9d)[^\x07\x1b\x80-\x9f\n]*(?:\x07|\x9c|\x1b\\)"   # no opener in a body: linear on a flood
    r"|(?:\x1b[PX^_]|[\x90\x98\x9e\x9f])[^\x1b\x80-\x9f\n]*(?:\x9c|\x1b\\)"
    r"|\x1b[ -/]*[0-~]")
# characters that show nothing but are not in the Cf category (Unicode's default-ignorable ones): variation selectors
# and the like can carry hidden text
HIDDEN = re.compile("[\u034f\u115f\u1160\u17b4\u17b5\u180b-\u180f\u2065\u3164\ufe00-\ufe0f\uffa0\ufff0-\ufff8"
                    "\U000e0000-\U000e0fff]")


class Refused(Exception):
    pass


def read(path):
    try:
        if path is None:
            data = sys.stdin.buffer.read(LIMIT + 1)
        else:
            with open(path, "rb") as f:
                data = f.read(LIMIT + 1)
    except OSError:
        raise Refused("could not read the file")
    if len(data) > LIMIT:
        raise Refused("the text is over 256 KiB")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        raise Refused("the text is not UTF-8")


def clean(text):
    text = text.replace("\r\n", "\n").replace("\r", "\n").replace("\u2028", "\n").replace("\u2029", "\n")
    text = HIDDEN.sub("", ESCAPES.sub("", text))
    return "".join(c for c in text if c in "\n\t" or unicodedata.category(c) not in ("Cc", "Cf"))


def words(line):
    """The line's words alone, spaced and lower-cased: punctuation, spacing and width forms do not tell two apart."""
    return " %s " % " ".join(re.findall(r"[^\W_]+", unicodedata.normalize("NFKC", line).casefold()))


def spoofed(lines):
    """A line that holds the words of a marker or of one of load's banner lines."""
    marks = [words(m) for m in (BEGIN, END, TOP, BOTTOM)]
    return any(m in words(line) for line in lines for m in marks)


def scan(guard, text):
    try:
        rc = subprocess.run([guard, "--scan"], input=text.encode("utf-8"), stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=60).returncode
    except (OSError, subprocess.SubprocessError):
        rc = None
    if rc == 10:
        raise Refused("the text looks like it holds a key; take it out (and rotate it if it was shared)")
    if rc != 0:
        raise Refused("the text could not be checked for keys (bin/paste-guard --scan)")


def block(lines):
    out = "".join(x + "\n" for x in [BEGIN] + lines + [END])
    if len(out.encode("utf-8")) > LIMIT:
        raise Refused("the text is over 256 KiB")
    return out


def lines_of(text):
    lines = text.split("\n")
    if lines[-1] == "":
        lines.pop()
    return lines


def share(raw, guard):
    lines = lines_of(clean(raw))
    if not "".join(lines).strip():
        raise Refused("there is no text")
    if spoofed(lines):
        raise Refused("the text holds a marker or banner line of a shared prompt")
    out = block(lines)
    scan(guard, raw)   # as given and as printed: stripping characters can join the two halves of a key
    scan(guard, out)
    scan(guard, re.sub(r"(?m)^[ \t]*(?:>[ \t]*)+", "", out))   # a key wrapped inside a quoted mail
    return out


def inner(raw):
    lines = lines_of(clean(raw))
    begins = [i for i, x in enumerate(lines) if x.strip() == BEGIN]
    ends = [i for i, x in enumerate(lines) if x.strip() == END]
    if len(begins) != 1 or len(ends) != 1 or begins[0] > ends[0]:
        raise Refused("need exactly one BEGIN ADE PROMPT line and one END ADE PROMPT line after it")
    body = lines[begins[0] + 1:ends[0]]
    if not "".join(body).strip():
        raise Refused("there is no text between the markers")
    if spoofed(body):
        raise Refused("the text holds a marker or banner line of its own")
    return body


def save(hub, name, text):
    """Write text to <hub>/.local/prompts/<name>.prompt: new, 0600, through no symlink, and only where git ignores it."""
    local = os.path.join(hub, ".local")
    folder = os.path.join(local, "prompts")
    target = os.path.join(folder, name + ".prompt")
    if any(os.path.islink(p) for p in (local, folder, target)):
        raise Refused(".local, .local/prompts or the file is a symlink")
    if os.path.lexists(target):
        raise Refused("a prompt is already saved under that name")
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}   # GIT_DIR would answer for another repo
    ignored = subprocess.run(["git", "-C", hub, "check-ignore", "-q", ".local/prompts/%s.prompt" % name], env=env,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
    if ignored != 0:
        raise Refused("git does not ignore .local/ in this hub, so a saved prompt would be synced")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fds = [os.open(hub, os.O_RDONLY | os.O_DIRECTORY)]
    try:
        for part in (".local", "prompts"):
            try:
                os.mkdir(part, 0o700, dir_fd=fds[-1])
            except FileExistsError:
                pass
            fds.append(os.open(part, flags, dir_fd=fds[-1]))
        os.fchmod(fds[-1], 0o700)
        fd = os.open(name + ".prompt", os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=fds[-1])
        try:
            with os.fdopen(fd, "wb") as f:
                os.fchmod(f.fileno(), 0o600)
                f.write(text.encode("utf-8"))
        except BaseException:
            os.unlink(name + ".prompt", dir_fd=fds[-1])
            raise
    finally:
        for fd in fds:
            os.close(fd)


def main(argv):
    mode, hub, guard, saving, name = argv[:5]
    path = argv[5] if len(argv) > 5 else None
    if saving == "1" and not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,39}", name):
        raise Refused("a name is 1 to 40 of a-z, 0-9 and -, and does not start with -")
    raw = read(path)
    if mode == "share":
        out = share(raw, guard)
    else:
        body = inner(raw)
        if saving == "1":
            kept = block(body)
            scan(guard, kept)
            save(hub, name, kept)
        out = "".join(x + "\n" for x in [TOP] + body + [BOTTOM])
    try:
        sys.stdout.buffer.write(out.encode("utf-8"))
        sys.stdout.buffer.flush()
    except OSError:
        if saving != "1":
            raise
        # the file is written: say so, never "refused" (a retry would find the name taken)
        print("prompt: saved to .local/prompts/%s.prompt, but the text could not be printed" % name, file=sys.stderr)
        sys.stderr.flush()
        os._exit(1)
    if mode == "share":
        print("prompt: Read it before you send it: the check finds key shapes only, not passwords, names or "
              "client data.", file=sys.stderr)
    elif saving == "1":
        print("prompt: saved to .local/prompts/%s.prompt" % name, file=sys.stderr)


try:
    main(sys.argv[1:])
except Refused as e:
    print("prompt: refused: %s" % e, file=sys.stderr)
    sys.exit(1)
except BaseException:
    print("prompt: refused: something went wrong", file=sys.stderr)   # never a traceback: it could quote the text
    os._exit(1)
