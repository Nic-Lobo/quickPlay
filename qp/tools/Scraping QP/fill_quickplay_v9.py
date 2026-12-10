#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Befuellt die Quickplay-Listen ROMData.dat und History.dat.

Quellen (einstellbar unten bei SOURCE_MODE):
    gamelist.xml   EmulationStation (lokal)
    ScreenScraper  https://screenscraper.fr  (Web-API v2)

Alle Dateien liegen im selben Ordner wie dieses Script:
    gamelist.xml   (optional, wird nur gelesen)
    ROMData.dat    (Spalten Firma / Jahr / Genre / Rating / Spieler werden gefuellt)
    History.dat    (wird komplett neu erzeugt; muss nicht existieren)
    ss_cache.json  (wird automatisch angelegt: gemerkte ScreenScraper-Antworten)

Zuordnung: ueber den ROM-Dateinamen (ROMData.dat Pfad-Spalte), nicht ueber den Titel.
Rating:    5 - Excellent, 4 - Good, 3 - Average, 2 - Poor, 1 - Crap
Spieler:   "1" -> "1 Player", sonst z.B. "1-2 Players"
Von vorhandenen Dateien wird einmalig eine .bak-Kopie angelegt.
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

# =============================================================== EINSTELLUNGEN
# Woher kommen die Infos?
#   "xml"                    nur EmulationStation gamelist.xml
#   "xml_then_screenscraper" gamelist.xml, fehlende Spiele aus ScreenScraper
#   "xml_then_screenscraper"          alles direkt von ScreenScraper
SOURCE_MODE = "screenscraper"

# Welches Feld in die Spalte "Firma" der ROMData.dat?  "developer" oder "publisher"
COMPANY_FIELD = "developer"

# Text fuer den Kopf der History.dat ("Quelle der Infos"). Leer = automatisch
# (EmulationStation gamelist.xml / ScreenScraper je nach tatsaechlich genutzter Quelle).
# History.dat-Modus:
#   "merge"   vorhandene History.dat bleibt unveraendert, nur NEUE Spiele werden angehaengt.
#             Zeilen der ROMData.dat, die schon in der History.dat stehen, werden uebersprungen
#             (keine Abfrage, keine Aenderung). Ideal fuer Unterordner/Systeme, in die
#             nach und nach Spiele dazukommen.
#   "rebuild" History.dat wird komplett neu erzeugt (alter Stand geht verloren).
HISTORY_MODE = "merge"

# Zeilen der ROMData.dat, die schon in der History.dat stehen, aber in ROMData.dat noch
# unvollstaendig sind (Firma/Jahr/Genre/Rating/Spieler leer), werden trotzdem befuellt.
#   False = bereits vollstaendige Zeilen nicht anfassen (spart ScreenScraper-Abfragen)
#   True  = alle Zeilen neu befuellen (ueberschreibt auch manuelle Korrekturen)
ROMDATA_UPDATE_EXISTING = False

HISTORY_SOURCE_TEXT = "ScreenScraper"

# ----- ScreenScraper -----------------------------------------------------------
# Eigener ScreenScraper-Account (optional, bringt hoehere Tageslimits / mehr Threads)
SS_USER = ""
SS_PASSWORD = ""
# Entwickler-Zugang der Software (bei ScreenScraper beantragen, siehe Forum).
# Ohne diese beiden Werte lehnt die API Anfragen ab.
SS_DEVID = ""
SS_DEVPASSWORD = ""
SS_SOFTNAME = "QuickplayListFiller"

# ScreenScraper System-ID (z.B. 57 = PlayStation). Leer/0 = ohne Systemangabe suchen.
# Liste: https://www.screenscraper.fr/api2/systemesListe.php (oder auf der Webseite)
SS_SYSTEM_ID = 66

SS_LANG = "en"                                  # Sprache fuer Beschreibung / Genre
SS_REGIONS = ["us", "wor", "eu", "ss", "jp"]    # Reihenfolge fuer Name / Datum
SS_HASH_FILES = True        # MD5 der ROM-Datei mitsenden, wenn sie lokal erreichbar ist
SS_MAX_HASH_MB = 200        # groessere Dateien werden nicht gehasht
SS_NAME_SEARCH = True       # Fallback: Namenssuche, wenn Hash/Dateiname nichts findet
# Zertifikatspruefung der HTTPS-Verbindung. Nur auf False setzen, wenn ScreenScraper
# "certificate has expired / CERTIFICATE_VERIFY_FAILED" meldet und du der Verbindung
# trotzdem vertraust (Zugangsdaten gehen dann ungeprueft ueber das Netz!).
# Tipp: Mit "pip install certifi" nutzt das Script automatisch ein aktuelles
# Zertifikats-Bundle - das behebt den Fehler oft, ohne die Pruefung abzuschalten.
SS_VERIFY_SSL = True
SS_DELAY = 0.1              # Sekunden Pause zwischen Anfragen (Ratenlimit)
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


# ------------------------------------------------------------------ Helfer
def rom_stem(path):
    """'E:\\roms\\Foo (USA).zip' oder './Foo (USA).zip' -> 'Foo (USA)'"""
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
    """Einheitliches Spiele-Dict. rating01 = Bewertung von 0.0 bis 1.0 (oder None)."""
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
    """Fehler, bei dem weitere Abfragen sinnlos sind (Zertifikat, Zugangsdaten)."""


def _pick(items, key, prefs):
    """Aus Liste [{key: 'us', text: ...}] den besten Eintrag nach Vorgabe waehlen."""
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
    """ScreenScraper-'jeu'-Objekt -> make_game()-Dict."""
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
        rating01 = float(note) / 20.0                  # ScreenScraper: Note von 0-20
    return make_game(name, desc, date, dev, pub, " / ".join(names), players, rating01)


def parse_json(body):
    """JSON tolerant parsen: ScreenScraper liefert teils rohe Zeilenumbrueche/Tabs in Texten
    (strict=False) oder PHP-Warnungen vor/hinter dem JSON."""
    try:
        return json.loads(body, strict=False)
    except ValueError:
        a, b = body.find("{"), body.rfind("}")
        if a != -1 and b > a:
            try:
                return json.loads(body[a:b + 1], strict=False)
            except ValueError:
                pass
        raise SSError("Antwort von ScreenScraper nicht lesbar: " + body.strip()[:120].replace("\n", " "))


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
        try:                                   # optional: aktuelles CA-Bundle (pip install certifi)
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
                raise QuotaExceeded("Tageslimit bei ScreenScraper erreicht (HTTP %d)" % e.code)
            if e.code == 404:
                return None                                  # nicht gefunden
            if e.code in (401, 403):
                raise SSFatal("Zugangsdaten abgelehnt (HTTP %d) - SS_DEVID/SS_DEVPASSWORD/"
                              "SS_USER/SS_PASSWORD pruefen" % e.code)
            if e.code in (429, 423, 500, 502, 503) and attempt < 2:
                time.sleep(5 * (attempt + 1))                # Server ausgelastet -> warten
                continue
            raise SSError("HTTP %d von ScreenScraper" % e.code)
        except (urllib.error.URLError, ssl.SSLError) as e:
            reason = getattr(e, "reason", e)
            if isinstance(reason, ssl.SSLError) or isinstance(e, ssl.SSLError):
                raise SSFatal("SSL-Zertifikatsfehler (%s). Pruefe Datum/Uhrzeit des PCs und ob "
                              "https://api.screenscraper.fr im Browser oeffnet. Falls das "
                              "Zertifikat serverseitig abgelaufen ist, kannst du im "
                              "Definitionsteil SS_VERIFY_SSL = False setzen." % reason)
            if attempt < 2:
                time.sleep(3)
                continue
            raise SSError("Keine Verbindung zu ScreenScraper: %s" % reason)
    if not body.strip().startswith("{"):                     # Fehler kommen teils als Klartext
        low = body.lower()
        if "quota" in low or "maximum" in low:
            raise QuotaExceeded(body.strip()[:150])
        if "non trouv" in low or "not found" in low:
            return None
        raise SSError("Unerwartete Antwort: " + body.strip()[:150])
    return parse_json(body).get("response", {})


def file_hashes(path):
    """(md5, groesse) der lokalen Datei oder (None, None)."""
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
    """Spiel bei ScreenScraper abfragen. Gibt make_game()-Dict oder None zurueck."""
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
    """Alle $info=-Namen der vorhandenen History.dat (klein geschrieben)."""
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
        for nm in names:                       # je Name ein eigener Eintrag
            k = nm.strip().lower()
            if k in seen:                      # Duplikat-Check: $info-Name schon vorhanden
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
        print("History.dat : %d doppelte Eintraege uebersprungen:" % len(dups))
        for d in dups:
            print("   = " + d)
    return len(entries)


# ------------------------------------------------------------------ main
def main():
    if SOURCE_MODE not in ("xml", "xml_then_screenscraper", "screenscraper"):
        sys.exit("SOURCE_MODE ungueltig: " + SOURCE_MODE)
    if not os.path.isfile(ROM_FILE):
        sys.exit("Datei fehlt: " + ROM_FILE)
    use_xml = SOURCE_MODE in ("xml", "xml_then_screenscraper")
    use_ss = SOURCE_MODE in ("xml_then_screenscraper", "screenscraper")
    if use_xml and not os.path.isfile(XML_FILE) and SOURCE_MODE == "xml":
        sys.exit("Datei fehlt: " + XML_FILE)
    if use_ss and not (SS_DEVID and SS_DEVPASSWORD):
        sys.exit("Fuer ScreenScraper bitte SS_DEVID und SS_DEVPASSWORD im Definitionsteil eintragen.")

    xml_games = load_xml_games() if use_xml else {}
    xml_lower = {k.lower(): k for k in xml_games}
    lines, rows = read_romdata()
    cache = load_cache() if use_ss else {}
    if use_ss:
        atexit.register(save_cache, cache)    # auch bei Strg+C / Fehler sichern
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
                skipped += 1                  # ROMData-Zeile schon voll, History vorhanden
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
                    print("  ScreenScraper: %s -> %s" % (stem, "gefunden" if g else "nicht gefunden"))
                except QuotaExceeded as e:
                    print("  ! %s - weitere Abfragen gestoppt, bisherige Treffer bleiben "
                          "im Cache (morgen erneut starten)." % e)
                    ss_stop = True
                    g = None
                except SSFatal as e:
                    print("  ! %s - weitere Abfragen gestoppt." % e)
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
        print("Nichts zu tun: alle %d ROMs sind in ROMData.dat vollstaendig und stehen in der History.dat." % skipped)
        return
    if not games and not xml_games:
        sys.exit("Keine Infos erhalten - ROMData.dat und History.dat wurden NICHT veraendert.")
    write_romdata(lines, rows, games)
    # Spiele nur in der XML (nicht in ROMData) kommen zusaetzlich in History.dat
    for k, g in xml_games.items():
        if k not in games:
            games[k] = g
            used.add("EmulationStation gamelist.xml")
    n = build_history(games, rows, sorted(used) or ["-"])

    print("ROMData.dat : %d von %d Zeilen befuellt" % (sum(1 for r in rows if r.get("key")), len(rows)))
    if ss_stop:
        print("   ! ScreenScraper-Abfrage vorzeitig gestoppt: %d ROMs ohne Infos (siehe Meldung oben)." % len(miss))
    else:
        for m in miss:
            print("   ! keine Infos gefunden fuer ROM: " + m)
    for k in xml_games:
        if k not in {r.get("key") for r in rows} and k.strip().lower() not in hist_known:
            print("   ! nicht in ROMData.dat (nur in History.dat): " + k)
    if HISTORY_MODE == "merge":
        print("History.dat : %d ROMs schon vorhanden (unveraendert), %d neue Eintraege angehaengt"
              % (in_hist_n, n))
    else:
        print("History.dat : %d Eintraege geschrieben" % n)


if __name__ == "__main__":
    main()
