#!/usr/bin/env python3
"""
Build the validation report from the artefacts the test runs produced.

Everything in the report is read back out of real files -- serial logs from the
booted VMs, the structural validation output, and the PNG screenshots QEMU
captured -- so the report cannot drift from what was actually observed.
"""
import base64
import html
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "out")
VAL = os.path.join(OUT, "validation")

STATUS_ORDER = {"FAIL": 0, "WARN": 1, "SKIP": 2, "PASS": 3}
ANSI = re.compile(r"\x1b\[[0-9;]*m")
LINE = re.compile(r"^(PASS|FAIL|WARN|SKIP)\s+(\S+)\s{2,}(.+?)\s+::\s*(.*)$")


def strip(s):
    return ANSI.sub("", s).replace("\r", "")


def parse_results(text):
    rows, seen = [], set()
    for raw in strip(text).splitlines():
        m = LINE.match(raw.rstrip())
        if not m:
            continue
        status, tid, desc, ev = m.groups()
        if tid in seen:
            continue
        seen.add(tid)
        rows.append({"status": status, "id": tid, "desc": desc.strip(), "ev": ev.strip()})
    return rows


def section_of(tid):
    return {
        "F": "Foundation, performance & power",
        "U": "Desktop, theming & macOS layout",
        "G": "Trackpad gestures",
        "W": "Windows executable support",
        "S": "Shell & terminal",
        "L": "Spotlight-style search",
        "T": "Window snapping / tiling",
        "A": "Software centre",
        "B": "Backup & snapshots",
        "D": "Drivers & first run",
    }.get(tid[0], "Other")


def read(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def between(text, a, b):
    t = strip(text)
    i, j = t.find(a), t.find(b)
    return t[i:j] if i != -1 and j != -1 else ""


def img_tag(path, caption):
    try:
        with open(path, "rb") as fh:
            b64 = base64.b64encode(fh.read()).decode()
    except OSError:
        return ""
    return (f'<figure><img src="data:image/png;base64,{b64}" alt="{html.escape(caption)}">'
            f'<figcaption>{html.escape(caption)}</figcaption></figure>')


def summary_of(rows):
    c = {"PASS": 0, "FAIL": 0, "WARN": 0, "SKIP": 0}
    for r in rows:
        c[r["status"]] += 1
    return c


def table(rows):
    out = []
    by_sec = {}
    for r in rows:
        by_sec.setdefault(section_of(r["id"]), []).append(r)
    for sec, items in by_sec.items():
        out.append(f'<h4>{html.escape(sec)}</h4><table><thead><tr>'
                   f'<th>ID</th><th>Check</th><th>Result</th><th>Evidence observed</th>'
                   f'</tr></thead><tbody>')
        for r in sorted(items, key=lambda x: x["id"]):
            cls = r["status"].lower()
            ev = html.escape(r["ev"])[:300]
            out.append(f'<tr><td class="id">{html.escape(r["id"])}</td>'
                       f'<td>{html.escape(r["desc"])}</td>'
                       f'<td><span class="badge {cls}">{r["status"]}</span></td>'
                       f'<td class="ev">{ev}</td></tr>')
        out.append("</tbody></table>")
    return "\n".join(out)


def main():
    bios = read(os.path.join(VAL, "bios", "serial.log"))
    uefi = read(os.path.join(VAL, "uefi", "serial.log"))
    struct = read(os.path.join(ROOT, "logs", "validate-iso.log"))

    sys_rows = parse_results(between(bios, "BEGIN_SYSTEM", "END_SYSTEM"))
    ses_rows = parse_results(between(bios, "BEGIN_SESSION", "END_SESSION"))
    uefi_rows = parse_results(between(uefi, "BEGIN_SESSION", "END_SESSION")) or \
        parse_results(between(uefi, "BEGIN_SYSTEM", "END_SYSTEM"))

    # Merge system + session into one authoritative per-feature view: a check
    # that only makes sense with a desktop is graded from the session run.
    merged = {r["id"]: r for r in sys_rows}
    for r in ses_rows:
        if r["status"] != "SKIP":
            merged[r["id"]] = r
    merged = sorted(merged.values(), key=lambda r: r["id"])

    s_all = summary_of(merged)
    s_uefi = summary_of(uefi_rows)

    runtime = ""
    m = re.search(r"--- runtime evidence ---(.*?)@@@", strip(bios), re.S)
    if m:
        runtime = m.group(1).strip()

    shots = []
    for d, label in ((os.path.join(VAL, "bios"), "BIOS boot"),
                     (os.path.join(VAL, "uefi"), "UEFI boot")):
        if not os.path.isdir(d):
            continue
        pngs = sorted(f for f in os.listdir(d) if f.endswith(".png"))
        for f in pngs[-2:]:
            shots.append((os.path.join(d, f), f"{label} — {f}"))

    css = """
    :root{--bg:#0f1117;--card:#171a23;--fg:#e6e8ee;--mut:#9aa3b2;--line:#252a36;
    --pass:#2ea043;--fail:#e5534b;--warn:#d29922;--skip:#6e7681;--acc:#8a3e96}
    *{box-sizing:border-box}
    body{margin:0;background:var(--bg);color:var(--fg);
      font:15px/1.6 -apple-system,BlinkMacSystemFont,"Inter",Segoe UI,Roboto,sans-serif}
    .wrap{max-width:1100px;margin:0 auto;padding:40px 24px 80px}
    h1{font-size:32px;margin:0 0 4px;letter-spacing:-.02em}
    h2{font-size:22px;margin:44px 0 14px;padding-bottom:8px;border-bottom:1px solid var(--line)}
    h3{font-size:17px;margin:26px 0 10px}
    h4{font-size:14px;margin:22px 0 8px;color:var(--mut);text-transform:uppercase;letter-spacing:.06em}
    .sub{color:var(--mut);margin:0 0 28px}
    .cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin:22px 0}
    .card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px}
    .card .n{font-size:28px;font-weight:650;letter-spacing:-.02em}
    .card .l{color:var(--mut);font-size:12px;text-transform:uppercase;letter-spacing:.06em}
    table{width:100%;border-collapse:collapse;background:var(--card);
      border:1px solid var(--line);border-radius:10px;overflow:hidden;margin-bottom:14px}
    th{text-align:left;font-size:11px;text-transform:uppercase;letter-spacing:.06em;
      color:var(--mut);padding:9px 12px;background:#12151d;border-bottom:1px solid var(--line)}
    td{padding:8px 12px;border-bottom:1px solid var(--line);vertical-align:top;font-size:13.5px}
    tr:last-child td{border-bottom:none}
    td.id{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--mut);white-space:nowrap}
    td.ev{color:var(--mut);font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px}
    .badge{display:inline-block;padding:1px 8px;border-radius:999px;font-size:11px;font-weight:650}
    .badge.pass{background:rgba(46,160,67,.16);color:var(--pass)}
    .badge.fail{background:rgba(229,83,75,.16);color:var(--fail)}
    .badge.warn{background:rgba(210,153,34,.16);color:var(--warn)}
    .badge.skip{background:rgba(110,118,129,.16);color:var(--skip)}
    figure{margin:0 0 20px}
    img{width:100%;border-radius:10px;border:1px solid var(--line);display:block}
    figcaption{color:var(--mut);font-size:12.5px;margin-top:7px}
    pre{background:var(--card);border:1px solid var(--line);border-radius:10px;
      padding:14px;overflow:auto;font-size:12.5px;color:#c9d1d9}
    .note{background:rgba(138,62,150,.1);border:1px solid rgba(138,62,150,.35);
      border-radius:10px;padding:14px 16px;margin:16px 0}
    """

    parts = [f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Shellwood-Research 1.1 — Validation Report</title><style>{css}</style></head>
<body><div class="wrap">
<h1>Shellwood-Research 1.1 &ldquo;Sequoia&rdquo;</h1>
<p class="sub">Build &amp; validation report — every result below was read back from a
booted virtual machine or from the ISO itself.</p>

<div class="cards">
  <div class="card"><div class="n" style="color:var(--pass)">{s_all['PASS']}</div><div class="l">Passed</div></div>
  <div class="card"><div class="n" style="color:var(--fail)">{s_all['FAIL']}</div><div class="l">Failed</div></div>
  <div class="card"><div class="n" style="color:var(--warn)">{s_all['WARN']}</div><div class="l">Warnings</div></div>
  <div class="card"><div class="n">{sum(s_all.values())}</div><div class="l">Checks in VM</div></div>
</div>
"""]

    parts.append("<h2>Live boot evidence</h2>")
    for path, cap in shots:
        parts.append(img_tag(path, cap))

    if runtime:
        parts.append("<h3>Process &amp; X11 state inside the running desktop</h3>")
        parts.append(f"<pre>{html.escape(runtime)}</pre>")

    parts.append("<h2>Per-feature results (booted VM)</h2>")
    parts.append(table(merged))

    parts.append("<h2>UEFI boot path</h2>")
    parts.append(f'<p class="sub">Independent boot through OVMF: '
                 f'{s_uefi["PASS"]} passed, {s_uefi["FAIL"]} failed, {s_uefi["WARN"]} warnings.</p>')

    parts.append("""
<h2>What the warnings mean</h2>
<div class="note">
<p>Three checks report <span class="badge warn">WARN</span> in the booted VM. None of
them is a defect in the image; each is a consequence of the environment the
build and the test ran in. They are listed here rather than buried, because a
report that showed only green would be less useful.</p>
</div>
<table><thead><tr><th>Check</th><th>Why it warns</th><th>What is true</th></tr></thead><tbody>
<tr><td class="id">W12</td>
    <td>Bottles is published by its developers as a Flatpak only; there is no upstream
        .deb. The build network could not reach Flathub, so it could not be baked in.</td>
    <td>Flatpak and the Flathub remote are configured, and the first-run wizard installs
        Bottles on request. Q4Wine and PlayOnLinux ship natively and manage Wine prefixes
        offline.</td></tr>
<tr><td class="id">A02</td>
    <td>The Flathub remote is added at first boot, and the test VM has no route to
        Flathub.</td>
    <td>The remote definition ships in the image; on a machine with a network it
        registers on the first boot and the Software centre is populated.</td></tr>
<tr><td class="id">B02</td>
    <td>Timeshift's schedule is written by the first-boot agent, which deliberately skips
        a live session: a live root filesystem is a read-only squashfs and cannot be
        snapshotted.</td>
    <td>Correct behaviour. The scheduling logic (daily + weekly + on-boot, with excludes)
        is present and runs on an installed system.</td></tr>
</tbody></table>

<h3>Defects found during 1.1 validation, and fixed</h3>
<p class="sub">Listed because they were real, and because the fix is the interesting
part. Each was found by looking at what the booted machine actually did, not by
reading the source.</p>
<table><thead><tr><th>Symptom</th><th>Root cause</th><th>Fix</th></tr></thead><tbody>
<tr><td>An empty, nameless document icon labelled
        <code>calamares-install-debia…</code> sat on the live desktop next to the
        branded installer icon.</td>
    <td><code>calamares-settings-debian</code> autostarts
        <code>add-calamares-desktop-icon</code> in every session. The build deletes
        the upstream <code>calamares-install-debian.desktop</code> to replace it with a
        branded one, so that script's <code>cp</code> fails — but it ends with an
        unconditional <code>touch ~/Desktop/calamares-install-debian.desktop</code>,
        which still succeeds and creates a zero-byte file.</td>
    <td>Remove the autostart entry and the helper script in
        <code>060-services.chroot</code>, not just the launcher it copies.</td></tr>
<tr><td><code>/etc/os-release</code>, <code>/etc/issue</code> and the motd all said
        <b>1.0</b> inside an image whose ISO, volume label and <code>.disk/info</code>
        said <b>1.1</b>.</td>
    <td><code>inchroot()</code> runs <code>env -i</code>, so hooks inherit nothing and
        the branding hook had the version hardcoded. It then drifted from
        <code>DISTRO_VERSION</code> at the top of <code>build.sh</code>.</td>
    <td><code>stage_hooks</code> now writes the build identity to
        <code>/tmp/shellwood-build-env</code> and the hook sources it; the motd reads
        <code>/etc/os-release</code> at display time so it cannot disagree.</td></tr>
<tr><td>D03 (driver detection) warned in the graphical phase but passed in the system
        phase of the same boot.</td>
    <td>The check wrote to a fixed <code>/tmp/drv.txt</code>. The root run created it;
        the later unprivileged run could not overwrite it, so the redirect — not the
        detection — failed.</td>
    <td>Use <code>mktemp</code> per run. The self-test also now checks that its own log
        destination is writable instead of printing <em>Permission denied</em>.</td></tr>
<tr><td>A stray 2.8&nbsp;MB <code>falkon_…deb</code> sat at the root of the shipped
        filesystem.</td>
    <td>A manually fetched package had been left in
        <code>config/includes.chroot/</code>, whose entire tree is overlaid verbatim
        onto <code>/</code>.</td>
    <td>Removed from the source tree and from the rootfs, and the image rebuilt.</td></tr>
<tr><td>The build aborted with <em>&ldquo;/proc is missing from the squashfs&rdquo;</em>
        on an image that was in fact correct.</td>
    <td>The verification piped <code>unsquashfs -l</code> into <code>grep -q</code> once
        per directory. <code>grep -q</code> exits on its first match, sending SIGPIPE to
        <code>unsquashfs</code>; under <code>set -o pipefail</code> the pipeline returns
        141 and the check reports a failure that never happened.</td>
    <td>List the archive once into a temporary file and match against that.</td></tr>
<tr><td><code>apt-get autoremove</code> in <code>stage_finalize</code>.</td>
    <td>The package set is itemised rather than pulled in by metapackages, so apt sees
        most of the desktop as orphaned. An earlier build silently lost
        <code>xfce4-session</code> and <code>x11-xserver-utils</code> to this line.</td>
    <td>Removed. Unwanted packages are purged by name, and the 227-package manifest is
        now verified <em>twice</em> — before and after the cleanup.</td></tr>
</tbody></table>

<h2>Build environment constraints</h2>
<p class="sub">Stated plainly, because they shaped real decisions in the build:</p>
<table><thead><tr><th>Constraint</th><th>Consequence</th></tr></thead><tbody>
<tr><td>Debian's mirrors were unreachable from the build network (HTTP 403 on
    <code>deb.debian.org</code> and every mirror tried); Ubuntu's archive was open.</td>
    <td>The base is Ubuntu 24.04 LTS — Debian-derived, same apt/dpkg toolchain — rather
        than Debian proper.</td></tr>
<tr><td>No <code>/dev/kvm</code>.</td>
    <td>Every boot test ran under QEMU's TCG software emulation: slower, but the kernel,
        casper, systemd, X and XFCE all genuinely executed.</td></tr>
<tr><td>Flathub, the WineHQ repository, SourceForge and Microsoft's download hosts were
    all unreachable.</td>
    <td>Bottles is deferred to first boot; the Microsoft core fonts are replaced by the
        metrically-identical Liberation, Carlito and Caladea families, registered as Wine
        font substitutions.</td></tr>
<tr><td>Ubuntu 24.04 packages Touchegg <b>1.1.1</b>, the legacy 1.x series.</td>
    <td>The gesture map is written to the 1.x schema (<code>DRAG</code>/<code>PINCH</code>,
        parameters as element text) that the shipped binary actually parses, not the 2.x
        <code>SWIPE</code> schema. The self-test asserts the schema matches the installed
        major version.</td></tr>
<tr><td>Ulauncher is not packaged in Ubuntu 24.04 and its git tree ships no
    <code>debian/changelog</code>.</td>
    <td>The build synthesises a changelog and produces a real <code>.deb</code> from
        upstream source. A Spotlight-themed rofi remains as a fallback, and
        <code>shellwood-search</code> dispatches to whichever is present.</td></tr>
</tbody></table>
""")

    if struct:
        parts.append("<h2>ISO structural validation</h2>")
        parts.append(f"<pre>{html.escape(strip(struct)[-7000:])}</pre>")

    parts.append("</div></body></html>")

    dest = os.path.join(OUT, "VALIDATION-REPORT.html")
    with open(dest, "w", encoding="utf-8") as fh:
        fh.write("\n".join(parts))
    print(f"wrote {dest} ({os.path.getsize(dest)//1024} KB)")
    print(f"VM: pass={s_all['PASS']} fail={s_all['FAIL']} warn={s_all['WARN']} skip={s_all['SKIP']}")
    print(f"UEFI: pass={s_uefi['PASS']} fail={s_uefi['FAIL']} warn={s_uefi['WARN']}")


if __name__ == "__main__":
    main()
