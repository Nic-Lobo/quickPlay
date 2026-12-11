#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
scraping_qp.py - prepares work folders for fill_quickplay_v9.py

Reads the list systems_for_scraping.txt (if it is empty, systems_for_softlinks.txt
is used). For each entry (folder relative to <QP>\\data, e.g. "Console\\1990 - Philips CD-I")
a work folder is created next to this script with:

    fill_quickplay_v9.py   copy of the template, adjusted (SS_SYSTEM_ID, SOURCE_MODE, HISTORY_MODE)
    gamelist.xml           from ES-DE (if there is one)
    ROMData.dat            copy from <QP>\\data\\<entry>
    History.dat            copy of the existing History.dat (only in "merge" mode)

Each work folder also gets a copy_back.bat. It copies the edited ROMData.dat to
<QP>\\data\\<entry> and the History.dat to the history folder
(<QP>\\history\\<set> <system>, e.g. "No-Intro Sega Genesis 32X"). Existing files are backed up first.

The default is a TEST RUN (changes nothing). With --run the folders and batch files are created.

Steps:
    1. enter the systems in systems_for_scraping.txt
    2. scraping_test.bat   -> check the log
    3. scraping_run.bat    -> the work folders are created
    4. start fill_quickplay_v9.py in each work folder
    5. close QuickPlay, start copy_back.bat in the work folder

From QuickPlay (Tools tab, scraping_tool.bat with "%ROMDATA%"):
    --folder "<entry>"  only this one list instead of systems_for_scraping.txt
    --open              create the work folder (like --run) and then open it in Explorer;
                        continue by hand with fill_quickplay_v9.py and copy_back.bat
"""
import argparse
import csv
import datetime
import os
import re
import shutil
import sys

# =============================================================== SETTINGS
# Local paths are set in paths.ini in the tools root folder (the folder above this script):
#   [Paths]  ESDir=<ES-DE folder>   QPDir=<QuickPlay folder, only if it is not found automatically>
PATHS_FILE = "paths.ini"

LIST_SCRAPING = "systems_for_scraping.txt"
LIST_SOFTLINKS = "systems_for_softlinks.txt"     # fallback if the first list is empty
MAPPING = "system_name_mapping.csv"              # QP system -> ES short name
SS_IDS = "ScreenScraper_IDs.csv"                 # ES short name -> ScreenScraper system ID
TEMPLATE = "fill_quickplay_v9.py"

# short guide written at the end of _info.txt in each work folder
INFO_GUIDE = """
=====================================================================
HOW TO GO ON
=====================================================================
1. Start fill_quickplay_v9.py (double-click or "python fill_quickplay_v9.py").
   Source: the gamelist.xml of ES-DE, if it is in this folder, and/or
   ScreenScraper. SS_SYSTEM_ID, SOURCE_MODE and HISTORY_MODE at the top
   of the script are already set for this system (see above).
   For ScreenScraper the script needs your own login data
   (SS_USER / SS_PASSWORD, SS_DEVID / SS_DEVPASSWORD).
2. Check the result: ROMData.dat (company, year, genre, rating, players) and
   History.dat in this folder.
3. Close QuickPlay and start copy_back.bat. It copies ROMData.dat and
   History.dat to QuickPlay. Files in QuickPlay that differ are backed
   up to Backup_<time> in this folder first.
4. Start QuickPlay again.

Notes
- SSL certificate error: try another Python ("python" instead of "py -3"),
  older or very new versions have other certificate lists.
- ss_cache.json remembers the answers of ScreenScraper. A second run
  does not ask again for games that are already known.
- Undo: copy the files from Backup_<time> back to QuickPlay.
- _before_<time>: state of this folder before it was created again.
"""

# ==============================================================================

LATIN1 = "latin-1"
SEPARATOR = "\xac"          # QP field separator in ROMData.dat
SCRIPTDIR = os.path.dirname(os.path.abspath(__file__))
STAMP = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")

LOG = []


def log(text="", *, show=True):
    LOG.append(text)
    if show:
        try:
            print(text)
        except UnicodeEncodeError:
            print(text.encode("ascii", "replace").decode("ascii"))


def save_log(mode):
    path = os.path.join(SCRIPTDIR, "scraping_%s_%s.log" % (STAMP, mode))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(LOG) + "\n")
    return path


def stop(text, mode):
    log("\nCANCELLED: " + text)
    print("Log: " + save_log(mode))
    sys.exit(1)


# ------------------------------------------------------------------ helpers
def ci_child(folder, name):
    """Find a file/folder regardless of letter case."""
    try:
        for n in os.listdir(folder):
            if n.lower() == name.lower():
                return os.path.join(folder, n)
    except OSError:
        pass
    return None


def find_set(romdir):
    """Set name from the ROM path, as in create_softlinks.ps1 (plus Redump)."""
    if re.search(r"(?i)good", romdir) or re.search(r"(?i)(?<!non-)(?<!non_)(?<!non )merged", romdir):
        return "Good"
    if re.search(r"(?i)no[- ]?intro", romdir):
        return "No-Intro"
    if re.search(r"(?i)tosec", romdir):
        return "TOSEC"
    if re.search(r"(?i)redump", romdir):
        return "Redump"
    return ""


def split_parts(entry):
    return [t for t in re.split(r"[\\/]", entry) if t]


def safe_name(s):
    return re.sub(r'[<>:"/\\|?*]', "_", s).strip(" .") or "System"


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def without_year(name):
    """'1990 - Philips CD-I' -> 'Philips CD-I', '1979-x AAE' -> 'AAE'."""
    return re.sub(r"^\s*\d{4}(?:\s*-\s*(?:\d{2,4}|x(?![A-Za-z])))?\s*(?:-\s*)?", "", name).strip()


def bat_text(s):
    """Make text safe for echo lines in a .bat."""
    s = s.replace("%", "%%")
    return re.sub(r"([\^&|<>()])", r"^\1", s)


def bat_path(p):
    return p.replace("%", "%%")


def ask(text, allowed, default, enter_ok=False):
    """Console question. Without a keyboard (e.g. Task Scheduler) the default is used."""
    if not sys.stdin or not sys.stdin.isatty():
        if default is None:
            return None                          # the caller decides (e.g. skip the system)
        log("  (no input possible - using '%s')" % default)
        return default
    while True:
        a = input(text).strip().lower()
        if not a:
            if default is not None:
                return default
            if enter_ok:
                return ""
            print("  Please enter: " + ", ".join(allowed))
            continue
        if a in allowed:
            return a
        print("  Please enter: " + ", ".join(allowed))


# ------------------------------------------------------------------ basics
def read_paths():
    """[Paths] from paths.ini in the tools root folder (or in the script folder) -> {key lower case: value}."""
    values = {}
    for folder in (os.path.dirname(SCRIPTDIR), SCRIPTDIR):
        p = ci_child(folder, PATHS_FILE)
        if not p:
            continue
        with open(p, "r", encoding="utf-8-sig", errors="replace") as f:
            for z in f:
                z = z.strip()
                if not z or z.startswith(";") or z.startswith("#") or z.startswith("["):
                    continue
                if "=" in z:
                    k, v = z.split("=", 1)
                    values[k.strip().lower()] = v.strip().rstrip("\\/")
        break
    return values


def find_qp(arg):
    if arg:
        return arg
    p = SCRIPTDIR
    for _ in range(6):
        dats = ci_child(p, "dats")
        if dats and ci_child(dats, "emulators.ini"):
            return p
        new = os.path.dirname(p)
        if new == p:
            break
        p = new
    return read_paths().get("qpdir", "")


def read_emulators(ini):
    system_of = {}
    sec = None
    with open(ini, "r", encoding=LATIN1, errors="replace") as f:
        for z in f:
            z = z.rstrip("\r\n")
            m = re.match(r"^\s*\[(.+)\]\s*$", z)
            if m:
                sec = m.group(1)
                continue
            m = re.match(r"^\s*system\s*=\s*(.*?)\s*$", z, re.I)
            if sec and m:
                system_of[sec] = m.group(1)
    return system_of


def search_file(name):
    places = [SCRIPTDIR, os.path.join(os.path.dirname(SCRIPTDIR), "Softlinks_QP_ES"),
              os.path.join(QPDIR, "Softlinks_QP_ES")]
    for folder in places:
        p = ci_child(folder, name)
        if p:
            return p
    return None


def read_mapping():
    path = search_file(MAPPING)
    es = {}
    if not path:
        return es, None
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        for z in csv.DictReader(f, delimiter=";"):
            e = (z.get("ES_name") or "").strip()
            if not e:
                continue
            new = (z.get("QP_name") or z.get("QP_neu") or "").strip()   # QP_neu: older column name
            old = (z.get("QP_alt") or "").strip()
            if new:
                es[new] = e
            if old:
                es.setdefault(old, e)
    return es, path


def read_ssids():
    path = ci_child(SCRIPTDIR, SS_IDS)
    ids = {}
    if not path:
        return ids, None
    with open(path, "r", encoding="utf-8-sig", newline="") as f:
        for z in csv.DictReader(f, delimiter=";"):
            e = (z.get("ES_name") or "").strip()
            i = (z.get("SS_ID") or "").strip()
            if e and i.isdigit():
                ids[e] = int(i)
    return ids, path


def read_list(arg):
    """Returns (entries, source). Empty scraping list -> softlinks list."""
    def entries(path):
        if not path or not os.path.isfile(path):
            return []
        with open(path, "r", encoding="utf-8-sig", errors="replace") as f:
            return [z.strip().strip("\\/") for z in f
                    if z.strip() and not z.strip().startswith("#")]
    if arg:
        return entries(arg), arg
    p1 = ci_child(SCRIPTDIR, LIST_SCRAPING)
    e = entries(p1)
    if e:
        return e, p1
    p2 = search_file(LIST_SOFTLINKS)
    return entries(p2), p2


def read_romdata(dat):
    r = {"game": "", "emulator": "", "romdir": "", "count": 0, "problem": ""}
    first = None
    with open(dat, "r", encoding=LATIN1, errors="replace") as f:
        for z in f:
            fl = z.rstrip("\r\n").split(SEPARATOR)
            if len(fl) >= 6 and fl[4].strip():
                r["count"] += 1
                if first is None:
                    first = fl
    if not first:
        r["problem"] = "no game line in the ROMData.dat"
        return r
    r["game"], r["emulator"] = first[0], first[5]
    r["romdir"] = re.sub(r"[\\/][^\\/]*$", "", first[4].strip())
    return r


# ------------------------------------------------------------------ ES-DE gamelist
def find_gamelist(esdir, es):
    roms = os.path.join(esdir, "ROMs")
    settings = os.path.join(esdir, "ES-DE", "settings", "es_settings.xml")
    if os.path.isfile(settings):
        try:
            x = open(settings, "r", encoding="utf-8", errors="replace").read()
            m = re.search(r'name="ROMDirectory"\s+value="([^"]+)"', x)
            if m:
                roms = m.group(1).replace("/", os.sep) if os.sep == "\\" else m.group(1)
        except OSError:
            pass
    cand = [os.path.join(esdir, "ES-DE", "gamelists", es, "gamelist.xml"),
            os.path.join(roms, es, "gamelist.xml")]
    present = [k for k in cand if os.path.isfile(k)]
    if not present:
        return None, cand
    present.sort(key=lambda p: os.path.getmtime(p), reverse=True)   # the newest wins
    return present[0], cand


# ------------------------------------------------------------------ history folder
def history_file(folder):
    return ci_child(folder, "History.dat")


def find_history(qp, entry, qp_system, set_name=""):
    """Returns (folder|None, kind, candidates).
    kind: 'exact' | 'similar' | 'ambiguous' | 'none'"""
    hroot = ci_child(qp, "history")
    if not hroot or not os.path.isdir(hroot):
        return None, "none", []
    parts = split_parts(entry)
    last = parts[-1]
    names = [("%s %s" % (set_name, qp_system)).strip() if (set_name and qp_system) else "",
             entry.replace("\\", os.sep).replace("/", os.sep), last, qp_system, without_year(last)]
    for n in names:
        if not n:
            continue
        p = os.path.join(hroot, n)
        if os.path.isdir(p) and history_file(p):
            return p, "exact", []
    # all folders with a History.dat (depth <= 3)
    found = []
    for root, dirs, files in os.walk(hroot):
        depth = os.path.relpath(root, hroot).count(os.sep) + (0 if root == hroot else 1)
        if depth > 3:
            dirs[:] = []
            continue
        if root != hroot and any(d.lower() == "history.dat" for d in files):
            found.append(root)
    keys = [k for k in (norm(without_year(last)), norm(qp_system)) if len(k) >= 4]
    rated = []
    for folder in found:
        nf = norm(os.path.basename(folder))
        s = 0
        for k in keys:
            if k == nf:
                s = max(s, 100)
            elif k in nf:
                s = max(s, 80 - min(30, len(nf) - len(k)))
            elif len(nf) >= 4 and nf in k:
                s = max(s, 60)
        if s:
            rated.append((s, folder))
    rated.sort(key=lambda t: (-t[0], t[1]))
    if not rated:
        return None, "none", []
    top = [o for s, o in rated if s == rated[0][0]]
    if len(top) == 1:
        return top[0], "similar", [o for s, o in rated[:5]]
    return None, "ambiguous", [o for s, o in rated[:8]]


def count_history(file):
    try:
        with open(file, "r", encoding=LATIN1, errors="replace") as f:
            return sum(1 for z in f if z.startswith("$info="))
    except OSError:
        return 0


# ------------------------------------------------------------------ adjust the template
def adjust_template(text, source_mode, ss_id, history_mode):
    notes = []

    def set_line(pattern, line, text):
        new, n = re.subn(pattern, lambda m: line, text, count=1, flags=re.M)
        if n == 0:
            notes.append("line not found: " + line.split("=")[0].strip())
        return new

    text = set_line(r"^SOURCE_MODE\s*=[^\r\n]*", 'SOURCE_MODE = "%s"' % source_mode, text)
    text = set_line(r"^SS_SYSTEM_ID\s*=[^\r\n]*", "SS_SYSTEM_ID = %d" % ss_id, text)
    text = set_line(r"^HISTORY_MODE\s*=[^\r\n]*", 'HISTORY_MODE = "%s"' % history_mode, text)
    return text, notes


def back_up_existing(path, backup_dir):
    if os.path.exists(path):
        os.makedirs(backup_dir, exist_ok=True)
        shutil.copy2(path, os.path.join(backup_dir, os.path.basename(path)))


# ------------------------------------------------------------------ main
def main():
    global QPDIR
    ap = argparse.ArgumentParser(description="Prepare work folders for fill_quickplay")
    ap.add_argument("--run", action="store_true", help="really create the folders and batch files (else test run)")
    ap.add_argument("--history", choices=["ask", "merge", "new"], default="ask",
                    help="what to do with an existing History.dat (default: ask)")
    ap.add_argument("--qp", help="QuickPlay folder")
    ap.add_argument("--es", help="EmulationStation folder")
    ap.add_argument("--list", help="another list instead of systems_for_scraping.txt")
    ap.add_argument("--folder", help="only this one entry (relative to <QP>\\data) instead of the list")
    ap.add_argument("--open", action="store_true",
                    help="create and then open the work folder in Explorer (for the start from QuickPlay)")
    args = ap.parse_args()
    if args.open:
        args.run = True
    mode = "RUN" if args.run else "TEST"
    QPDIR = find_qp(args.qp)
    esdir = args.es or read_paths().get("esdir", "")
    if not QPDIR:
        stop("QuickPlay folder not found (the script is not below <QuickPlay>\\tools; "
             "otherwise set QPDir= in paths.ini)", mode)

    log("=== Scraping QP - %s - %s ===" % (mode, datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")))
    datadir = ci_child(QPDIR, "data") or os.path.join(QPDIR, "data")
    emu_ini = os.path.join(ci_child(QPDIR, "dats") or os.path.join(QPDIR, "dats"), "emulators.ini")
    template = os.path.join(SCRIPTDIR, TEMPLATE)
    for p in (datadir, emu_ini):
        if not os.path.exists(p):
            stop("missing: " + p, mode)
    if not os.path.isfile(template):
        stop("template missing: %s (please put fill_quickplay_v9.py into the script folder)" % template, mode)
    log("QP          : " + QPDIR)
    log("ES          : " + (esdir or "(not set - paths.ini ESDir=, gamelist.xml is not searched)"))

    emusys = read_emulators(emu_ini)
    mapping, mpath = read_mapping()
    if not mapping:
        stop("%s not found (searched in the script folder and in Softlinks_QP_ES)" % MAPPING, mode)
    ssids, ssp = read_ssids()
    log("Mapping     : " + mpath)
    log("SS IDs      : %s (%d systems)" % (ssp or "MISSING - SS_SYSTEM_ID stays 0", len(ssids)))

    if args.folder:
        entries, lsource = [args.folder.strip().strip("\\/")], "parameter --folder"
    else:
        entries, lsource = read_list(args.list)
    if not entries:
        stop("No entries. Please enter systems in %s (the softlinks list is empty or missing as well)."
             % LIST_SCRAPING, mode)
    log("List        : %s  (%d entries)" % (lsource, len(entries)))
    if not args.run:
        log("Test run - nothing is created.")

    # unique work folder names
    lasts = [split_parts(e)[-1] for e in entries]
    work_names = []
    for e, l in zip(entries, lasts):
        if lasts.count(l) > 1 and len(split_parts(e)) > 1:
            work_names.append(safe_name(" - ".join(split_parts(e)[-2:])))
        else:
            work_names.append(safe_name(l))

    state = {"all": None}
    batch = []
    ok = 0
    for entry, wname in zip(entries, work_names):
        log("\n### " + entry, show=True)
        folder = os.path.join(datadir, entry.replace("\\", os.sep))
        if not os.path.isdir(folder):
            cand = []
            target = split_parts(entry)[-1].lower()
            for w, dirs, _ in os.walk(datadir):
                cand += [os.path.join(w, d) for d in dirs if d.lower() == target]
            if len(cand) != 1:
                log("  ERROR: folder not found or not unique (%d matches)" % len(cand))
                continue
            folder = cand[0]
        dat = ci_child(folder, "ROMData.dat")
        if not dat:
            log("  SKIPPED: no ROMData.dat in " + folder)
            continue
        r = read_romdata(dat)
        if r["problem"]:
            log("  SKIPPED: " + r["problem"])
            continue
        qp_system = emusys.get(r["emulator"], "")
        es = mapping.get(qp_system, "")
        log("  Data         : %s  (%d games)" % (folder, r["count"]))
        log("  Game/emul.   : %s / %s" % (r["game"], r["emulator"]))
        if not qp_system:
            log("  NOTE         : emulator '%s' not in emulators.ini - system unknown" % r["emulator"])
        log("  System       : %s  ->  ES: %s" % (qp_system or "?", es or "(no ES name)"))
        set_name = find_set(r["romdir"])
        log("  Set          : %s  (from the ROM path %s)" % (set_name or "unknown", r["romdir"]))

        # ScreenScraper ID
        ss_id = ssids.get(es, 0) if es else 0
        if ss_id:
            log("  SS system ID : %d" % ss_id)
        else:
            log("  SS system ID : unknown - SS_SYSTEM_ID stays 0 (search without system, less exact)")

        # gamelist.xml
        gl, cand = (None, [])
        if es and esdir:
            gl, cand = find_gamelist(esdir, es)
        if gl:
            log("  gamelist.xml : " + gl)
            source_mode = "xml_then_screenscraper"
        else:
            log("  gamelist.xml : not found%s - ScreenScraper only" %
                (" (searched: " + "; ".join(cand) + ")" if cand else ""))
            source_mode = "screenscraper"

        # history folder
        hdir, kind, candidates = find_history(QPDIR, entry, qp_system, set_name)
        hroot = ci_child(QPDIR, "history") or os.path.join(QPDIR, "history")
        if kind == "exact":
            log("  History      : %s  (name matches)" % hdir)
        elif kind in ("similar", "ambiguous"):
            if kind == "similar":
                log("  History      : %s  (similar name - please confirm)" % hdir)
            else:
                log("  History      : several similar folders:")
                for i, k in enumerate(candidates, 1):
                    log("      %d) %s" % (i, k))
            if args.run:
                if kind == "similar":
                    a = ask("  Use this history folder? [Y]es / [N]o, create a new one: ", ("y", "n"), None)
                    if a is None:
                        log("  SKIPPED: history folder unclear and no input possible - "
                            "please start scraping_run.bat in a window and answer the question.")
                        continue
                    if a != "y":
                        hdir = None
                else:
                    a = ask("  Choose a number or press Enter for a new folder: ",
                            tuple(str(i) for i in range(1, len(candidates) + 1)), None, enter_ok=True)
                    if a is None:
                        log("  SKIPPED: history folder ambiguous and no input possible - "
                            "please start scraping_run.bat in a window and choose.")
                        continue
                    hdir = candidates[int(a) - 1] if a else None
                log("  -> " + (hdir if hdir else "new history folder"))
            else:
                if kind == "ambiguous":
                    hdir = None
        if kind == "none":
            log("  History      : no matching folder found")
        new_folder = False
        if not hdir:
            new_folder = True
            if qp_system:
                new_name = ("%s %s" % (set_name, qp_system)).strip()      # e.g. "No-Intro Sega Genesis 32X"
            else:
                new_name = split_parts(entry)[-1]
            hdir = os.path.join(hroot, safe_name(new_name))
            log("  History new  : %s  (created by the batch file)" % hdir)

        hexisting = None if new_folder else history_file(hdir)
        history_mode = "merge"
        if hexisting:
            n = count_history(hexisting)
            log("  History.dat  : exists, %d entries" % n)
            if args.history in ("merge", "new"):
                history_mode = args.history
            elif state["all"]:
                history_mode = state["all"]
            elif args.run:
                a = ask("  Existing History.dat: [M]erge (only add new entries), [N]ew, "
                        "[AM] always merge, [AN] always new: ", ("m", "n", "am", "an"), "m")
                if a in ("am", "an"):
                    state["all"] = "merge" if a == "am" else "new"
                    history_mode = state["all"]
                else:
                    history_mode = "merge" if a == "m" else "new"
            else:
                log("               (the run asks: merge or new)")
            log("  History mode : %s" % ("merge - existing entries stay, only new ones are added"
                                         if history_mode == "merge"
                                         else "new - History.dat is created completely new (the old one is backed up)"))

        # work folder
        work = os.path.join(SCRIPTDIR, wname)
        log("  Work folder  : " + work)
        if args.run:
            os.makedirs(work, exist_ok=True)
            backup = os.path.join(work, "_before_" + STAMP)
            # ROMData.dat
            target = os.path.join(work, "ROMData.dat")
            back_up_existing(target, backup)
            shutil.copy2(dat, target)
            # gamelist.xml
            gz = os.path.join(work, "gamelist.xml")
            if gl:
                back_up_existing(gz, backup)
                shutil.copy2(gl, gz)
            # History.dat
            hz = os.path.join(work, "History.dat")
            if hexisting and history_mode == "merge":
                back_up_existing(hz, backup)
                shutil.copy2(hexisting, hz)
            # template
            with open(template, "rb") as f:
                raw = f.read().decode("utf-8", errors="surrogateescape")
            new_text, notes = adjust_template(
                raw, source_mode, ss_id, "merge" if history_mode == "merge" else "rebuild")
            for h in notes:
                log("  WARNING template: " + h)
            vz = os.path.join(work, TEMPLATE)
            back_up_existing(vz, backup)
            with open(vz, "wb") as f:
                f.write(new_text.encode("utf-8", errors="surrogateescape"))
            # info
            with open(os.path.join(work, "_info.txt"), "w", encoding="utf-8") as f:
                f.write("Entry          : %s\nQP data        : %s\nSystem         : %s\nES name        : %s\n"
                        "SS system ID   : %s\ngamelist.xml   : %s\nHistory target : %s\nHistory mode   : %s\n"
                        "Created        : %s\n" % (entry, folder, qp_system, es, ss_id or "-", gl or "-",
                                                    hdir, history_mode, STAMP))
                f.write(INFO_GUIDE)
                if new_folder:
                    f.write("\nATTENTION: the history folder is new. After copying back, assign it once to\n"
                            "the system in QuickPlay: %s\n" % hdir)
            log("  created      : ROMData.dat%s%s, %s" % (", gamelist.xml" if gl else "",
                                                        ", History.dat" if (hexisting and history_mode == "merge") else "",
                                                        TEMPLATE))
        batch.append({"name": entry, "work": work, "data": folder, "rom_target": dat,
                      "hdir": hdir, "hnew": new_folder})
        ok += 1

    log("\n%d of %d entries prepared." % (ok, len(entries)))
    if args.run and batch:
        for e in batch:
            bpath = os.path.join(e["work"], "copy_back.bat")
            write_batch(bpath, e)
            log("Batch        : " + bpath)
        log("Next steps: start fill_quickplay_v9.py in each work folder, close QuickPlay,")
        log("            then run copy_back.bat there.")
    elif not args.run:
        log("Test run finished. To create the folders: scraping_run.bat")
    if args.open:
        for e in batch:
            log("Opening work folder: " + e["work"])
            if hasattr(os, "startfile"):
                os.startfile(e["work"])
    print("Log: " + save_log(mode))


def write_batch(path, e):
    """Copy-back batch in the work folder (sources relative to %~dp0, targets absolute)."""
    rz = e["rom_target"]
    hz = os.path.join(e["hdir"], "History.dat")
    z = ["@echo off",
         "chcp 65001 >nul",
         "rem Created by scraping_qp.py on " + datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
         "rem " + e["name"],
         "rem Copies the edited ROMData.dat and History.dat of this folder back to QuickPlay.",
         "rem Existing files that differ are backed up to Backup_<time> in this folder first.",
         "",
         "tasklist /FI \"IMAGENAME eq QP.exe\" 2>NUL | find /I \"QP.exe\" >NUL",
         "if not errorlevel 1 goto :qp_running",
         "set TS=",
         "for /f %%i in ('powershell -NoProfile -Command \"Get-Date -Format yyyyMMdd_HHmmss\" 2^>nul') do set TS=%%i",
         "if \"%TS%\"==\"\" set TS=%RANDOM%",
         "set \"BK=%~dp0Backup_%TS%\"",
         "",
         "echo.",
         "echo === %s" % bat_text(e["name"]),
         'call :copyfile "%%~dp0ROMData.dat" "%s" "%%BK%%"' % bat_path(rz),
         'if not exist "%s" mkdir "%s"' % (bat_path(e["hdir"]), bat_path(e["hdir"])),
         'call :copyfile "%%~dp0History.dat" "%s" "%%BK%%"' % bat_path(hz),
         "",
         "echo.",
         "echo Done. Backups (if needed): %BK%",
         "pause",
         "exit /b 0",
         "",
         ":qp_running",
         "echo QuickPlay is still running. Please close it first, otherwise it overwrites the files when it closes.",
         "pause",
         "exit /b 1",
         "",
         ":copyfile",
         "rem %~1 = source (work folder), %~2 = target (QuickPlay), %~3 = backup folder",
         'if not exist "%~1" goto :c_no_source',
         'if not exist "%~2" goto :c_copy',
         'fc /b "%~1" "%~2" >nul 2>&1',
         "if not errorlevel 1 goto :c_same",
         'mkdir "%~3" 2>nul',
         'copy /Y "%~2" "%~3\\" >nul',
         ":c_copy",
         'copy /Y "%~1" "%~2" >nul',
         "if errorlevel 1 goto :c_error",
         "echo   copied: %~2",
         "exit /b 0",
         ":c_same",
         "echo   unchanged, not copied (has fill_quickplay run yet?): %~2",
         "exit /b 0",
         ":c_error",
         "echo   ERROR copying to: %~2",
         "exit /b 1",
         ":c_no_source",
         "echo   skipped - source missing: %~1",
         "exit /b 0",
         ""]
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write("\r\n".join(z))


if __name__ == "__main__":
    QPDIR = ""
    try:
        main()
    except KeyboardInterrupt:
        print("\nCancelled.")
        sys.exit(130)
