#!/usr/bin/env python3
"""Ship gate: runs every project check on the current branch and prints only what fails.

Usage: python3 .claude/ship/gate.py [--base origin/main] [--self-test]
Config: .claude/ship/config.json, written by the ship-init skill. The base branch's config wins:
a branch can add a check, never drop or weaken one. Changes to this file and to the CI
workflow are refused by the ship-guard hook, which lives outside the repo.
On success it writes HEAD's sha to <git-dir>/ship-gate-ok: the ship-guard hook
refuses to open a PR without it. Full logs stay in <git-dir>/ship-gate/.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TAIL_LINES = 40
STAMP = "ship-gate-ok"
CONFIG = ".claude/ship/config.json"
LOCKFILES = {
    "package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "requirements.txt",
    "poetry.lock", "uv.lock", "Pipfile.lock", "pdm.lock", "Cargo.lock", "go.mod", "Gemfile.lock", "composer.lock",
    "mix.lock", "pubspec.lock", "gradle.lockfile", "pom.xml",
}


def git(*args):
    # quotePath=false keeps non-ASCII paths readable in diffs instead of octal-escaped
    return subprocess.run(["git", "-c", "core.quotePath=false", *args],
                          capture_output=True, text=True, check=True).stdout.strip()


def run(cmd, log_path):
    """Run a command (shell string or argv list), keep its full log on disk, return (ok, last lines).

    Each stream keeps its own tail: a dev server's stderr traces would push the failed test out of a shared one."""
    proc = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True, text=True)
    Path(log_path).write_text(proc.stdout + proc.stderr)
    tail = [line for stream in (proc.stdout, proc.stderr) for line in stream.splitlines()[-TAIL_LINES:]]
    return proc.returncode == 0, "\n".join(tail)


def added_ranges(diff_text):
    """Map each file to the line ranges a `git diff -U0` adds."""
    ranges, current = {}, None
    for line in diff_text.splitlines():
        if line.startswith("+++ "):
            path = line[4:].rstrip("\t")  # git appends a tab to paths containing spaces
            current = path[2:] if path.startswith("b/") else None  # "/dev/null" for a deleted file
        elif line.startswith("@@") and current:
            match = re.search(r"\+(\d+)(?:,(\d+))?", line)
            start, count = int(match.group(1)), int(match.group(2) or 1)
            if count:
                ranges.setdefault(current, []).append((start, start + count - 1))
    return ranges


def touches(ranges, name, start, end):
    return any(a <= end and start <= b for a, b in ranges.get(name, []))


def resolve_base(branch):
    subprocess.run(["git", "fetch", "--quiet", "origin", branch], capture_output=True)
    remote = "origin/" + branch
    ok = subprocess.run(["git", "rev-parse", "--verify", "--quiet", remote], capture_output=True).returncode == 0
    return remote if ok else branch


def load_config(branch_cfg, merge_base):
    try:
        base_cfg = json.loads(git("show", f"{merge_base}:{CONFIG}"))
    except subprocess.CalledProcessError:
        return branch_cfg  # first setup: the base has no gate yet
    known = {check["name"] for check in base_cfg.get("checks", [])}
    added = [check for check in branch_cfg.get("checks", []) if check["name"] not in known]
    return {**branch_cfg, **base_cfg, "checks": base_cfg.get("checks", []) + added,
            "dependencies": base_cfg.get("dependencies", {})}  # a branch cannot ignore its own vulnerabilities


def check_secrets(merge_base, logdir):
    if not shutil.which("gitleaks"):
        return False, "gitleaks introuvable : brew install gitleaks"
    return run(["gitleaks", "git", "--no-banner", "--no-color", "--redact", "-v", "--log-level=warn",
                f"--log-opts={merge_base}..HEAD", "."], logdir / "secrets.log")


def check_semgrep(cfg, merge_base, logdir):
    if not shutil.which("semgrep"):
        return False, "semgrep introuvable : brew install semgrep"
    cmd = ["semgrep", "scan", "--metrics=off", "--error", "--quiet", "--emacs", f"--baseline-commit={merge_base}"]
    for config in cfg.get("configs", ["p/default"]):
        cmd += ["--config", config]
    return run(cmd, logdir / "semgrep.log")


def vulnerabilities(report):
    """Map (package, advisory id) to the affected version in an osv-scanner JSON report."""
    return {(pkg["package"]["name"], vuln["id"]): pkg["package"].get("version", "?")
            for result in report.get("results") or [] for pkg in result.get("packages") or []
            for vuln in pkg.get("vulnerabilities") or []}


def scan_lockfile(ref, path, folder):
    """Scan a copy of the lockfile at `ref`: next to the original, an osv-scanner.toml could mute findings."""
    copy = folder / path
    copy.parent.mkdir(parents=True, exist_ok=True)
    copy.write_text(git("show", f"{ref}:{path}") + "\n")
    proc = subprocess.run(["osv-scanner", "scan", "source", "--format", "json", "--lockfile", str(copy)],
                          capture_output=True, text=True)
    if proc.returncode == 128:  # no package in the file
        return {}
    if proc.returncode not in (0, 1):  # 1 = vulnerabilities found; anything else is a failed scan
        raise RuntimeError(proc.stderr.strip()[-1000:])
    return vulnerabilities(json.loads(proc.stdout))


def check_dependencies(cfg, ranges, merge_base, logdir):
    """Known vulnerabilities the branch adds. Those already on the base are Dependabot's job, not this PR's."""
    changed = [path for path in ranges if Path(path).name in LOCKFILES]
    if not changed:
        return True, ""
    if not shutil.which("osv-scanner"):
        return False, "osv-scanner introuvable : brew install osv-scanner"
    out = logdir / "osv"
    shutil.rmtree(out, ignore_errors=True)
    found = []
    for path in changed:
        try:
            before = scan_lockfile(merge_base, path, out / "base") if git("ls-tree", merge_base, "--", path) else {}
            after = scan_lockfile("HEAD", path, out / "head")
        except (RuntimeError, ValueError) as error:
            return False, f"osv-scanner a échoué sur {path}\n{error}"
        found += [f"{path} : {name}@{version} {vuln} (https://osv.dev/{vuln})"
                  for (name, vuln), version in sorted(after.items())
                  if (name, vuln) not in before and vuln not in cfg.get("ignore", [])]
    return not found, "\n".join(found)


def check_duplication(cfg, ranges, logdir):
    if not ranges:
        return True, ""
    if not shutil.which("npx"):
        return False, "npx introuvable : installe Node (jscpd tourne via npx)"
    out = logdir / "jscpd"
    shutil.rmtree(out, ignore_errors=True)
    cmd = ["npx", "-y", "jscpd@4", "--silent", "--gitignore", "--reporters", "json", "--output", str(out),
           "--min-tokens", str(cfg.get("minTokens", 50))]
    if cfg.get("ignore"):
        cmd += ["--ignore", ",".join(cfg["ignore"])]
    ok, log = run(cmd + cfg.get("paths", ["."]), logdir / "jscpd.log")
    report = out / "jscpd-report.json"
    if not ok or not report.exists():
        return False, "jscpd a échoué\n" + log
    clones = []
    for dup in json.loads(report.read_text())["duplicates"]:
        a, b = dup["firstFile"], dup["secondFile"]
        a_name, b_name = os.path.relpath(a["name"]), os.path.relpath(b["name"])
        if touches(ranges, a_name, a["start"], a["end"]) or touches(ranges, b_name, b["start"], b["end"]):
            clones.append(f'{a_name}:{a["start"]}-{a["end"]} = {b_name}:{b["start"]}-{b["end"]} ({dup["lines"]} lignes)')
    return not clones, "\n".join(clones)


def check_coverage(cov, base, logdir):
    runner = ["uvx"] if shutil.which("uvx") else ["pipx", "run"] if shutil.which("pipx") else None
    if not runner:
        return False, "uvx ou pipx introuvable (diff-cover) : brew install uv"
    absent = [report for report in cov["reports"] if not Path(report).exists()]
    if absent:
        return False, "rapport de couverture absent : " + ", ".join(absent) + " (les tests tournent-ils avec la couverture ?)"
    return run([*runner, "diff-cover", *cov["reports"], f"--compare-branch={base}",
                f"--fail-under={cov.get('failUnder', 90)}"], logdir / "coverage.log")


def coverage_missing():
    return False, 'coverage absent de config.json (mets "coverage": false pour l\'exclure)'


def plan(cfg, base, merge_base, ranges, logdir):
    """Ordered (name, function, args). Static scans first: they need the clean tree that tests may dirty."""
    steps = [
        ("secrets", check_secrets, (merge_base, logdir)),
        ("semgrep", check_semgrep, (cfg.get("semgrep", {}), merge_base, logdir)),
        ("dependencies", check_dependencies, (cfg.get("dependencies", {}), ranges, merge_base, logdir)),
        ("duplication", check_duplication, (cfg.get("duplication", {}), ranges, logdir)),
    ]
    steps += [(check["name"], run, (check["run"], logdir / f'{check["name"]}.log')) for check in cfg.get("checks", [])]
    cov = cfg.get("coverage")
    if cov is None:
        steps.append(("coverage", coverage_missing, ()))
    elif cov:
        steps.append(("coverage", check_coverage, (cov, base, logdir)))
    return steps


def self_test():
    diff = (
        "+++ b/x.ts\n@@ -1,0 +2,3 @@\n+a\n+b\n+c\n@@ -9 +12 @@\n-x\n+y\n@@ -20,2 +22,0 @@\n"
        "+++ /dev/null\n@@ -1,2 +0,0 @@\n"
        "+++ b/my file.ts\t\n@@ -0,0 +1 @@\n+z\n"
        "+++ b/café.ts\n@@ -0,0 +5,2 @@\n+q\n+r\n"
    )
    ranges = added_ranges(diff)
    assert ranges == {"x.ts": [(2, 4), (12, 12)], "my file.ts": [(1, 1)], "café.ts": [(5, 6)]}, ranges
    assert touches(ranges, "x.ts", 4, 8)
    assert not touches(ranges, "x.ts", 5, 11)
    assert not touches(ranges, "y.ts", 1, 99)
    report = {"results": [{"packages": [{"package": {"name": "a", "version": "1.0"}, "vulnerabilities": [{"id": "GHSA-1"}]},
                                        {"package": {"name": "b", "version": "2.0"}}]}]}
    assert vulnerabilities(report) == {("a", "GHSA-1"): "1.0"}
    assert vulnerabilities({"results": None}) == {}
    noisy = f"import sys; print('1 failed'); sys.stderr.write('[WebServer] trace\\n' * {TAIL_LINES + 1}); sys.exit(1)"
    with tempfile.TemporaryDirectory() as folder:
        log = Path(folder, "noisy.log")
        ok, detail = run([sys.executable, "-c", noisy], log)
        assert not ok and "1 failed" in detail, detail
        assert len(log.read_text().splitlines()) == TAIL_LINES + 2
    print("self-test OK")
    return 0


def main():
    parser = argparse.ArgumentParser(description="Ship gate: every project check, failures only.")
    parser.add_argument("--base", help="ref to compare against (default: origin/<config.base>)")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()

    os.chdir(git("rev-parse", "--show-toplevel"))
    git_dir = Path(git("rev-parse", "--absolute-git-dir"))
    stamp = git_dir / STAMP
    stamp.unlink(missing_ok=True)
    if git("status", "--porcelain"):
        print("❌ arbre de travail non propre : commite (ou ignore) tout avant le gate")
        return 1

    branch_cfg = json.loads(Path(CONFIG).read_text())
    base = args.base or resolve_base(branch_cfg.get("base", "main"))
    try:
        merge_base = git("merge-base", base, "HEAD")
    except subprocess.CalledProcessError:
        print(f"❌ base introuvable : {base}. Passe --base <ref>.")
        return 1
    cfg = load_config(branch_cfg, merge_base)
    ranges = added_ranges(git("diff", "-U0", "--no-color", merge_base, "HEAD"))
    logdir = git_dir / "ship-gate"
    logdir.mkdir(exist_ok=True)
    for report in (cfg.get("coverage") or {}).get("reports", []):
        Path(report).unlink(missing_ok=True)  # a stale report from an earlier run would be judged instead

    failed = []
    for name, check, check_args in plan(cfg, base, merge_base, ranges, logdir):
        start = time.monotonic()
        ok, detail = check(*check_args)
        print(f'{"✅" if ok else "❌"} {name} ({time.monotonic() - start:.0f}s)')
        if not ok:
            failed.append(name)
            print("   " + detail.replace("\n", "\n   "))
    if git("status", "--porcelain", "--untracked-files=no"):
        failed.append("arbre")
        print("❌ arbre : un check a modifié des fichiers suivis (formatage, snapshot). Commite-les, puis relance.")
    if failed:
        print(f"\nGate rouge : {', '.join(failed)}. Logs complets : {logdir}")
        return 1
    stamp.write_text(git("rev-parse", "HEAD"))
    print("\nGate vert.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
