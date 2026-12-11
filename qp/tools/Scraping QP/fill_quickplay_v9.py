#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Fills the QuickPlay lists ROMData.dat and History.dat.

Sources (set below in SOURCE_MODE):
    gamelist.xml   EmulationStation (local)
    ScreenScraper  https://screenscraper.fr  (web API v2)

All files are in the same folder as this script:
    gamelist.xml   (optional, only read)
    ROMData.dat    (the columns company / year / genre / rating / players are filled)
    History.dat    (created new or extended, see HISTORY_MODE; need not exist)
    ss_cache.json  (created automatically: remembered ScreenScraper answers)

Matching: by the ROM file name (path column of ROMData.dat), not by the title.
Rating:   5 - Excellent, 4 - Good, 3 - Average, 2 - Poor, 1 - Crap
Players:  "1" -> "1 Player", else e.g. "1-2 Players"
A .bak copy of existing files is made once.
"""
import atexit
import hashlib
import json
import os
import re
import shutil
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

# =============================================================== SETTINGS
# Where does the information come from?
#   "xml"                    EmulationStation gamelist.xml only
#   "xml_then_screenscraper" gamelist.xml, missing games from ScreenScraper
#   "screenscraper"          everything directly from ScreenScraper
SOURCE_MODE = "screenscraper"

# Which field goes into the "company" column of the ROMData.dat?  "developer" or "publisher"
COMPANY_FIELD = "developer"

# History.dat mode:
#   "merge"   the existing History.dat stays unchanged, only NEW games are appended.
#             Lines of the ROMData.dat that are already in the History.dat are skipped
#             (no query, no change). Ideal for subfolders/systems that get more
#             games over time.
#   "rebuild" the History.dat is created completely new (the old content is lost).
HISTORY_MODE = "merge"

# Lines of the ROMData.dat that are already in the History.dat but still incomplete
# in the ROMData.dat (company/year/genre/rating/players empty) are filled anyway.
#   False = do not touch lines that are already complete (saves ScreenScraper queries)
#   True  = fill all lines again (also overwrites manual corrections)
ROMDATA_UPDATE_EXISTING = False

# Text for the header of the History.dat ("source of the information"). Empty = automatic
# (EmulationStation gamelist.xml / ScreenScraper, depending on the source actually used).
HISTORY_SOURCE_TEXT = "ScreenScraper"

# ----- ScreenScraper -----------------------------------------------------------
# Your own ScreenScraper account (optional, gives higher daily limits / more threads)
SS_USER = ""
SS_PASSWORD = ""
# Developer access of the software (apply for it at ScreenScraper, see their forum).
# Without these two values the API refuses requests.
SS_DEVID = ""
SS_DEVPASSWORD = ""
SS_SOFTNAME = "QuickplayListFiller"

# ScreenScraper system ID (e.g. 57 = PlayStation). Empty/0 = search without a system.
# List: https://www.screenscraper.fr/api2/systemesListe.php (or on the website)
SS_SYSTEM_ID = 66

SS_LANG = "en"                                  # language for description / genre
SS_REGIONS = ["us", "wor", "eu", "ss", "jp"]    # order for name / date
SS_HASH_FILES = True        # send the MD5 of the ROM file if it can be reached locally
SS_MAX_HASH_MB = 200        # larger files are not hashed
SS_NAME_SEARCH = True       # fallback: search by name if hash/file name finds nothing
# Certificate check of the HTTPS connection. Only set it to False if ScreenScraper
# reports "certificate has expired / CERTIFICATE_VERIFY_FAILED" and you trust the
# connection anyway (the login data then go over the net unchecked!).
# Tip: with "pip install certifi" the script uses an up-to-date certificate bundle
# automatically - that often fixes the error without switching off the check.
SS_VERIFY_SSL = True
SS_DELAY = 0.1              # seconds of pause between requests (rate limit)
# ==============================================================================

COL_TITLE, COL_PATH = 0, 4
COL_COMPANY, COL_YEAR, COL_GENRE, COL_RATING, COL_PLAYERS = 6, 7, 8, 9, 17

SEP = b"\xac"
ENC = "cp1252"
EOL = "\r\n"
RATING_TEXT = {5: "5 - Excellent", 4: "4 - Good", 3: "3 - Average", 2: "2 - Poor", 1: "1 - Crap"}
SS_API = "https://api.screenscraper.fr/api2/"
DISC_EXT = {".cue", ".iso", ".chd", ".m3u", ".gdi", ".bin", ".img", ".pbp", ".ccd", ".mdf"}

BASE = os.path.dirname(os.path.abspath(__file__))
XML_FILE = os.path.join(BASE, "gamelist.xml")
ROM_FILE = os.path.join(BASE, "ROMData.dat")
HIS_FILE = os.path.join(BASE, "History.dat")
CACHE_FILE = os.path.join(BASE, "ss_cache.json")


# ------------------------------------------------------------------ helpers
def rom_stem(path):
    """'E:\\roms\\Foo (USA).zip' or './Foo (USA).zip' -> 'Foo (USA)'"""
    name = re.split(r"[\\/]", path.strip())[-1]
    return os.path.splitext(name)[0]


def rom_filename(path):
    return re.split(r"[\\/]", path.strip())[-1]


def clean(s):
    table = {"\u201c": '"', "\u201d": '"', "\u201e": '"', "\u2018": "'",
             "\u2019": "'", "\u2013": "-", "\u2014": "-", "\u2026": "..."}
    for k, v in table.items():
        s = s.replace(k, v)
    return s.encode(ENC, errors="replace").decode(ENC)


def players_text(p):
    p = (p or "").strip()
    if not p:
        return ""
    return "%s Player" % p if p == "1" else "%s Players" % p


def make_game(name, desc, year, developer, publisher, genre, players, rating01):
    """Uniform game dict. rating01 = rating from 0.0 to 1.0 (or None)."""
    try:
        score = RATING_TEXT[min(5, max(1, int(float(rating01) * 5 + 0.5)))]
    except (TypeError, ValueError):
        score = ""
    players = (players or "").strip()
    return {
        "name": clean(name or ""),
        "desc": clean(desc or ""),
        "year": (year or "")[:4],
        "developer": clean(developer or ""),
        "publisher": clean(publisher or ""),
        "genre": clean(genre or ""),
        "players": players_text(players),
        "players_raw": players,
        "rating": score,
        "score": score,
    }


# ------------------------------------------------------------------ gamelist.xml
def load_xml_games():
    games = {}
    if not os.path.isfile(XML_FILE):
        return games

    def txt(g, tag):
        el = g.find(tag)
        return (el.text or "").strip() if el is not None else ""

    for g in ET.parse(XML_FILE).getroot().findall("game"):
        stem = rom_stem(txt(g, "path"))
        rating = txt(g, "rating")
        games[stem] = make_game(txt(g, "name"), txt(g, "desc"), txt(g, "releasedate"),
                                txt(g, "developer"), txt(g, "publisher"), txt(g, "genre"),
                                txt(g, "players"), rating if rating else None)
    return games


# ------------------------------------------------------------------ ScreenScraper
class QuotaExceeded(Exception):
    pass


class SSError(Exception):
    pass


class SSFatal(SSError):
    """Error after which further queries make no sense (certificate, login data)."""


def _pick(items, key, prefs):
    """Choose the best entry from a list [{key: 'us', text: ...}] by preference."""
    if not items:
        return ""
    if isinstance(items, dict):
        return items.get("text", "")
    for p in prefs:
        for it in items:
            if it.get(key) == p:
                return it.get("text", "")
    return items[0].get("text", "")


def ss_parse(jeu):
    """ScreenScraper 'jeu' object -> make_game() dict."""
    name = _pick(jeu.get("noms"), "region", SS_REGIONS)
    desc = _pick(jeu.get("synopsis"), "langue", [SS_LANG, "en"])
    date = _pick(jeu.get("dates"), "region", SS_REGIONS)
    dev = (jeu.get("developpeur") or {}).get("text", "")
    pub = (jeu.get("editeur") or {}).get("text", "")
    players = (jeu.get("joueurs") or {}).get("text", "")
    genres = jeu.get("genres") or []
    names = []
    for g in genres:
        if str(g.get("principale", "0")) == "1":
            n = _pick(g.get("noms"), "langue", [SS_LANG, "en"])
            if n and n not in names:
                names.append(n)
    if not names and genres:
        n = _pick(genres[0].get("noms"), "langue", [SS_LANG, "en"])
        if n:
            names.append(n)
    rating01 = None
    note = (jeu.get("note") or {}).get("text", "")
    if str(note).strip().isdigit():
        rating01 = float(note) / 20.0                  # ScreenScraper: rating from 0-20
    return make_game(name, desc, date, dev, pub, " / ".join(names), players, rating01)


def parse_json(body):
    """Parse JSON tolerantly: ScreenScraper sometimes sends raw line breaks/tabs in texts
    (strict=False) or PHP warnings before/after the JSON."""
    try:
        return json.loads(body, strict=False)
    except ValueError:
        a, b = body.find("{"), body.rfind("}")
        if a != -1 and b > a:
            try:
                return json.loads(body[a:b + 1], strict=False)
            except ValueError:
                pass
        raise SSError("Answer from ScreenScraper not readable: " + body.strip()[:120].replace("\n", " "))


def ss_request(endpoint, **params):
    q = {"devid": SS_DEVID, "devpassword": SS_DEVPASSWORD, "softname": SS_SOFTNAME,
         "output": "json"}
    if SS_USER:
        q["ssid"], q["sspassword"] = SS_USER, SS_PASSWORD
    q.update({k: v for k, v in params.items() if v not in (None, "", 0)})
    url = SS_API + endpoint + "?" + urllib.parse.urlencode(q)
    req = urllib.request.Request(url, headers={"User-Agent": SS_SOFTNAME})
    if not SS_VERIFY_SSL:
        ctx = ssl._create_unverified_context()
    else:
        try:                                   # optional: current CA bundle (pip install certifi)
            import certifi
            ctx = ssl.create_default_context(cafile=certifi.where())
        except ImportError:
            ctx = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=40, context=ctx) as r:
                body = r.read().decode("utf-8", errors="replace")
            break
        except urllib.error.HTTPError as e:
            if e.code in (430, 431):
                raise QuotaExceeded("daily limit at ScreenScraper reached (HTTP %d)" % e.code)
            if e.code == 404:
                return None                                  # not found
            if e.code in (401, 403):
                raise SSFatal("login data refused (HTTP %d) - check SS_DEVID/SS_DEVPASSWORD/"
                              "SS_USER/SS_PASSWORD" % e.code)
            if e.code in (429, 423, 500, 502, 503) and attempt < 2:
                time.sleep(5 * (attempt + 1))                # server busy -> wait
                continue
            raise SSError("HTTP %d from ScreenScraper" % e.code)
        except (urllib.error.URLError, ssl.SSLError) as e:
            reason = getattr(e, "reason", e)
            if isinstance(reason, ssl.SSLError) or isinstance(e, ssl.SSLError):
                raise SSFatal("SSL certificate error (%s). Check the date/time of the PC and whether "
                              "https://api.screenscraper.fr opens in the browser. If the "
                              "certificate has expired on the server, you can set "
                              "SS_VERIFY_SSL = False in the settings part." % reason)
            if attempt < 2:
                time.sleep(3)
                continue
            raise SSError("no connection to ScreenScraper: %s" % reason)
    if not body.strip().startswith("{"):                     # errors sometimes come as plain text
        low = body.lower()
        if "quota" in low or "maximum" in low:
            raise QuotaExceeded(body.strip()[:150])
        if "non trouv" in low or "not found" in low:
            return None
        raise SSError("unexpected answer: " + body.strip()[:150])
    return parse_json(body).get("response", {})


def file_hashes(path):
    """(md5, size) of the local file or (None, None)."""
    if not (SS_HASH_FILES and path and os.path.isfile(path)):
        return None, None
    if os.path.splitext(path)[1].lower() in (".m3u", ".cue"):
        return None, None
    size = os.path.getsize(path)
    if size > SS_MAX_HASH_MB * 1024 * 1024:
        return None, None
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest(), size


def ss_lookup(path):
    """Look up a game at ScreenScraper. Returns a make_game() dict or None."""
    fname = rom_filename(path)
    ext = os.path.splitext(fname)[1].lower()
    md5, size = file_hashes(path)
    resp = ss_request("jeuInfos.php", systemeid=SS_SYSTEM_ID, romtype="iso" if ext in DISC_EXT else "rom",
                      romnom=fname, md5=md5, romtaille=size)
    time.sleep(SS_DELAY)
    jeu = (resp or {}).get("jeu")
    if jeu:
        return ss_parse(jeu)
    if SS_NAME_SEARCH:
        term = re.sub(r"\s*[\(\[][^)\]]*[\)\]]", "", rom_stem(path)).strip()
        resp = ss_request("jeuRecherche.php", systemeid=SS_SYSTEM_ID, recherche=term)
        time.sleep(SS_DELAY)
        for jeu in (resp or {}).get("jeux") or []:
            if jeu and jeu.get("noms"):
                return ss_parse(jeu)
    return None


def load_cache():
    try:
        return json.load(open(CACHE_FILE, encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_cache(cache):
    with open(CACHE_FILE, "w", encoding="utf-8") as f:
        json.dump(cache, f, ensure_ascii=False, indent=1)


# ------------------------------------------------------------------ ROMData.dat
def read_romdata():
    lines = open(ROM_FILE, "rb").read().split(b"\r\n")
    rows = []
    for i, line in enumerate(lines):
        cols = line.split(SEP)
        if i > 0 and len(cols) > COL_PLAYERS:
            path = cols[COL_PATH].decode(ENC)
            title = cols[COL_TITLE].decode(ENC)
            complete = all(cols[c].strip() for c in
                           (COL_COMPANY, COL_YEAR, COL_GENRE, COL_RATING, COL_PLAYERS))
            rows.append({"idx": i, "title": title, "path": path, "complete": complete,
                         "stem": rom_stem(path) or title})
    return lines, rows


def write_romdata(lines, rows, games):
    for r in rows:
        g = games.get(r["key"]) if r.get("key") else None
        if not g:
            continue
        cols = lines[r["idx"]].split(SEP)
        values = {COL_COMPANY: g[COMPANY_FIELD], COL_YEAR: g["year"], COL_GENRE: g["genre"],
                  COL_RATING: g["rating"], COL_PLAYERS: g["players"]}
        for idx, val in values.items():
            if val:
                cols[idx] = val.encode(ENC, errors="replace")
        lines[r["idx"]] = SEP.join(cols)
    if not os.path.exists(ROM_FILE + ".bak"):
        shutil.copy2(ROM_FILE, ROM_FILE + ".bak")
    open(ROM_FILE, "wb").write(b"\r\n".join(lines))


# ------------------------------------------------------------------ History.dat
def read_history_names():
    """All $info= names of the existing History.dat (lower case)."""
    names = set()
    if not os.path.isfile(HIS_FILE):
        return names
    for line in open(HIS_FILE, "rb").read().decode(ENC, errors="replace").splitlines():
        if line.startswith("$info="):
            n = line[6:].strip()
            if n.endswith(","):
                n = n[:-1]
            names.add(n.strip().lower())
    return names


def build_history(games, rows, used_sources):
    header = [
        "## History.dat - generated by fill_quickplay.py",
        "## All information in this file was taken from: "
        + (HISTORY_SOURCE_TEXT or " / ".join(used_sources)) + ".",
    ]
    merge = HISTORY_MODE == "merge" and os.path.isfile(HIS_FILE)
    entries, seen, dups = [], (read_history_names() if merge else set()), []
    done = {r["key"] for r in rows if r.get("key")}
    items = [(r["key"], r["title"]) for r in rows if r.get("key") and not r.get("in_hist")]
    items += [(k, k) for k in games if k not in done]
    for stem, title in items:
        g = games[stem]
        names = [title] if title == stem else [title, stem]
        year = "(%s)" % g["year"] if g["year"] else ""
        head = ("%s %s" % (g["name"] or stem, year)).strip()
        company = ""
        if g["year"] or g["developer"] or g["publisher"]:
            company = re.sub(r"\s+", " ", "(c) %s %s / %s" % (g["year"], g["developer"], g["publisher"])).strip()
        e = ["$info=@@,", "$bio", " ", " ", ("%s %s" % (head, company)).strip() + " ", " ", " "]
        if g["desc"]:
            e += [p.strip() for p in g["desc"].splitlines()] + [" ", " "]
        e += ["- TECHNICAL - ", " ", "Genre : %s " % g["genre"]]
        if g["developer"]:
            e.append("Developer : %s " % g["developer"])
        if g["publisher"]:
            e.append("Publisher : %s " % g["publisher"])
        if g["players_raw"]:
            e.append("Players : %s " % g["players_raw"])
        if g["score"]:
            e.append("Score : %s " % g["score"])
        e += [" ", " ", "$end", "", ""]
        for nm in names:                       # a separate entry for each name
            k = nm.strip().lower()
            if k in seen:                      # duplicate check: $info name already there
                dups.append(nm)
                continue
            seen.add(k)
            entries.append([e[0].replace("@@", nm)] + e[1:])
    body = [line for e in entries for line in e]
    if os.path.exists(HIS_FILE) and not os.path.exists(HIS_FILE + ".bak"):
        shutil.copy2(HIS_FILE, HIS_FILE + ".bak")
    if merge:
        if entries:
            old = open(HIS_FILE, "rb").read()
            old = old.rstrip(b"\r\n") + b"\r\n\r\n"
            with open(HIS_FILE, "wb") as f:
                f.write(old + EOL.join(body).encode(ENC, errors="replace"))
        return len(entries)
    content = EOL.join(header + [""] + body)
    with open(HIS_FILE, "wb") as f:
        f.write(content.encode(ENC, errors="replace"))
    if dups:
        print("History.dat : %d duplicate entries skipped:" % len(dups))
        for d in dups:
            print("   = " + d)
    return len(entries)


# ------------------------------------------------------------------ main
def main():
    if SOURCE_MODE not in ("xml", "xml_then_screenscraper", "screenscraper"):
        sys.exit("invalid SOURCE_MODE: " + SOURCE_MODE)
    if not os.path.isfile(ROM_FILE):
        sys.exit("file missing: " + ROM_FILE)
    use_xml = SOURCE_MODE in ("xml", "xml_then_screenscraper")
    use_ss = SOURCE_MODE in ("xml_then_screenscraper", "screenscraper")
    if use_xml and not os.path.isfile(XML_FILE) and SOURCE_MODE == "xml":
        sys.exit("file missing: " + XML_FILE)
    if use_ss and not (SS_DEVID and SS_DEVPASSWORD):
        sys.exit("For ScreenScraper please enter SS_DEVID and SS_DEVPASSWORD in the settings part.")

    xml_games = load_xml_games() if use_xml else {}
    xml_lower = {k.lower(): k for k in xml_games}
    lines, rows = read_romdata()
    cache = load_cache() if use_ss else {}
    if use_ss:
        atexit.register(save_cache, cache)    # save also on Ctrl+C / error
    games, miss, used = {}, [], set()
    ss_stop = False
    ss_new = 0

    hist_known = read_history_names() if HISTORY_MODE == "merge" else set()
    skipped = 0
    in_hist_n = 0
    for r in rows:
        stem = r["stem"]
        r["in_hist"] = bool(hist_known) and (r["title"].strip().lower() in hist_known
                                             or stem.strip().lower() in hist_known)
        if r["in_hist"]:
            in_hist_n += 1
            if r["complete"] and not ROMDATA_UPDATE_EXISTING:
                skipped += 1                  # ROMData line already complete, history there
                continue
        key = stem if stem in xml_games else xml_lower.get(stem.lower())
        if key:
            games[stem] = xml_games[key]
            r["key"] = stem
            used.add("EmulationStation gamelist.xml")
            continue
        if use_ss:
            if stem in cache:
                g = cache[stem]
            elif ss_stop:
                g = None
            else:
                try:
                    g = ss_lookup(r["path"])
                    cache[stem] = g
                    ss_new += 1
                    print("  ScreenScraper: %s -> %s" % (stem, "found" if g else "not found"))
                except QuotaExceeded as e:
                    print("  ! %s - further queries stopped, the matches so far stay "
                          "in the cache (start again tomorrow)." % e)
                    ss_stop = True
                    g = None
                except SSFatal as e:
                    print("  ! %s - further queries stopped." % e)
                    ss_stop = True
                    g = None
                except SSError as e:
                    print("  ! %s: %s" % (stem, e))
                    g = None
                if ss_new % 10 == 0:
                    save_cache(cache)
            if g:
                games[stem] = g
                r["key"] = stem
                used.add("ScreenScraper (screenscraper.fr)")
                continue
        miss.append("%s  (ROM: %s)" % (r["title"], stem))

    if use_ss:
        save_cache(cache)
    if HISTORY_MODE == "merge" and rows and skipped == len(rows):
        print("Nothing to do: all %d ROMs are complete in ROMData.dat and are in the History.dat." % skipped)
        return
    if not games and not xml_games:
        sys.exit("No information received - ROMData.dat and History.dat were NOT changed.")
    write_romdata(lines, rows, games)
    # games only in the XML (not in ROMData) also go into the History.dat
    for k, g in xml_games.items():
        if k not in games:
            games[k] = g
            used.add("EmulationStation gamelist.xml")
    n = build_history(games, rows, sorted(used) or ["-"])

    print("ROMData.dat : %d of %d lines filled" % (sum(1 for r in rows if r.get("key")), len(rows)))
    if ss_stop:
        print("   ! ScreenScraper queries stopped early: %d ROMs without information (see the message above)." % len(miss))
    else:
        for m in miss:
            print("   ! no information found for ROM: " + m)
    for k in xml_games:
        if k not in {r.get("key") for r in rows} and k.strip().lower() not in hist_known:
            print("   ! not in ROMData.dat (only in History.dat): " + k)
    if HISTORY_MODE == "merge":
        print("History.dat : %d ROMs already there (unchanged), %d new entries appended"
              % (in_hist_n, n))
    else:
        print("History.dat : %d entries written" % n)


if __name__ == "__main__":
    main()
