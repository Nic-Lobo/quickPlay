#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Scraping_QP.py - Arbeitsordner fuer fill_quickplay_v9.py vorbereiten

Liest die Liste Systeme_fuer_Scraping.txt (ist sie leer, wird Systeme_fuer_Softlinks.txt
verwendet). Je Eintrag (Ordner relativ zu <QP>\\data, z.B. "Console\\1990 - Philips CD-I")
entsteht neben diesem Skript ein Arbeitsordner mit:

    fill_quickplay_v9.py   Kopie der Vorlage, angepasst (SS_SYSTEM_ID, SOURCE_MODE, HISTORY_MODE)
    gamelist.xml           aus ES-DE (falls vorhanden)
    ROMData.dat            Kopie aus <QP>\\data\\<Eintrag>
    History.dat            Kopie der vorhandenen History.dat (nur im Modus "merge")

Zusaetzlich liegt in jedem Arbeitsordner eine Zurueckkopieren.bat. Sie kopiert die bearbeitete
ROMData.dat nach <QP>\\data\\<Eintrag> und die History.dat in den History-Ordner
(<QP>\\history\\<Set> <System>, z.B. "No-Intro Sega Genesis 32X"). Vorhandene Dateien werden vorher gesichert.

Standard ist ein TESTLAUF (aendert nichts). Mit --ausfuehren werden Ordner und Batch angelegt.

Ablauf:
    1. Systeme in Systeme_fuer_Scraping.txt eintragen
    2. Scraping_TEST.bat        -> Log pruefen
    3. Scraping_AUSFUEHREN.bat  -> Arbeitsordner entstehen
    4. in jedem Arbeitsordner fill_quickplay_v9.py starten
    5. QuickPlay schliessen, im Arbeitsordner Zurueckkopieren.bat starten

Aus QuickPlay (Tools-Reiter, scraping_tool.bat mit "%ROMDATA%"):
    --ordner "<Eintrag>"  nur diese eine Liste statt Systeme_fuer_Scraping.txt
    --oeffnen             Arbeitsordner anlegen (wie --ausfuehren) und danach im Explorer oeffnen;
                          weiter von Hand mit fill_quickplay_v9.py und Zurueckkopieren.bat
"""
import argparse
import csv
import datetime
import os
import re
import shutil
import sys

# =============================================================== EINSTELLUNGEN
# Lokale Pfade stehen in paths.ini im Tools-Hauptordner (Ordner ueber diesem Skript):
#   [Paths]  ESDir=<ES-DE-Ordner>   QPDir=<QuickPlay-Ordner, nur falls nicht automatisch gefunden>
PFADE_DATEI = "paths.ini"

LISTE_SCRAPING = "Systeme_fuer_Scraping.txt"
LISTE_SOFTLINKS = "Systeme_fuer_Softlinks.txt"   # Rueckfall, wenn die erste Liste leer ist
ZUORDNUNG = "Systemnamen_Zuordnung.csv"          # QP-System -> ES-Kurzname
SS_IDS = "ScreenScraper_IDs.csv"                 # ES-Kurzname -> ScreenScraper-System-ID
VORLAGE = "fill_quickplay_v9.py"

# Kurzanleitung, die in jedem Arbeitsordner unten in _info.txt steht
INFO_ANLEITUNG = """
=====================================================================
SO GEHT ES WEITER
=====================================================================
1. fill_quickplay_v9.py starten (Doppelklick oder "python fill_quickplay_v9.py").
   Quelle: gamelist.xml von ES-DE, falls sie in diesem Ordner liegt, und/oder
   ScreenScraper. Fuer dieses System sind SS_SYSTEM_ID, SOURCE_MODE und
   HISTORY_MODE oben im Skript schon eingestellt (siehe oben).
   Fuer ScreenScraper muessen im Skript eigene Zugangsdaten stehen
   (SS_USER / SS_PASSWORD, SS_DEVID / SS_DEVPASSWORD).
2. Ergebnis pruefen: ROMData.dat (Firma, Jahr, Genre, Rating, Spieler) und
   History.dat in diesem Ordner.
3. QuickPlay schliessen und Zurueckkopieren.bat starten. Sie kopiert
   ROMData.dat und History.dat nach QuickPlay. Abweichende Dateien in
   QuickPlay werden vorher nach Backup_<Zeit> in diesem Ordner gesichert.
4. QuickPlay wieder starten.

Hinweise
- SSL-Zertifikatsfehler: anderes Python probieren ("python" statt "py -3"),
  aeltere oder sehr neue Versionen haben andere Zertifikatslisten.
- ss_cache.json merkt sich die Antworten von ScreenScraper. Ein zweiter Lauf
  fragt bereits bekannte Spiele nicht noch einmal ab.
- Rueckgaengig: die Dateien aus Backup_<Zeit> zurueck nach QuickPlay kopieren.
- _vorher_<Zeit>: Stand dieses Ordners vor dem erneuten Anlegen.
"""

# ==============================================================================

LATIN1 = "latin-1"
TRENNER = "\xac"            # QP-Feldtrenner in ROMData.dat
SKRIPTDIR = os.path.dirname(os.path.abspath(__file__))
STAMP = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")

LOG = []


def log(text="", *, ausgabe=True):
    LOG.append(text)
    if ausgabe:
        try:
            print(text)
        except UnicodeEncodeError:
            print(text.encode("ascii", "replace").decode("ascii"))


def log_speichern(modus):
    pfad = os.path.join(SKRIPTDIR, "Scraping_%s_%s.log" % (STAMP, modus))
    with open(pfad, "w", encoding="utf-8") as f:
        f.write("\n".join(LOG) + "\n")
    return pfad


def abbruch(text, modus):
    log("\nABBRUCH: " + text)
    print("Log: " + log_speichern(modus))
    sys.exit(1)


# ------------------------------------------------------------------ Helfer
def ci_child(ordner, name):
    """Datei/Ordner ohne Beachtung der Gross-/Kleinschreibung finden."""
    try:
        for n in os.listdir(ordner):
            if n.lower() == name.lower():
                return os.path.join(ordner, n)
    except OSError:
        pass
    return None


def finde_set(romdir):
    """Set-Name aus dem ROM-Pfad, wie in Softlinks_anlegen.ps1 (plus Redump)."""
    if re.search(r"(?i)good", romdir) or re.search(r"(?i)(?<!non-)(?<!non_)(?<!non )merged", romdir):
        return "Good"
    if re.search(r"(?i)no[- ]?intro", romdir):
        return "No-Intro"
    if re.search(r"(?i)tosec", romdir):
        return "TOSEC"
    if re.search(r"(?i)redump", romdir):
        return "Redump"
    return ""


def split_teile(eintrag):
    return [t for t in re.split(r"[\\/]", eintrag) if t]


def sicherer_name(s):
    return re.sub(r'[<>:"/\\|?*]', "_", s).strip(" .") or "System"


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def ohne_jahr(name):
    """'1990 - Philips CD-I' -> 'Philips CD-I', '1979-x AAE' -> 'AAE'."""
    return re.sub(r"^\s*\d{4}(?:\s*-\s*(?:\d{2,4}|x(?![A-Za-z])))?\s*(?:-\s*)?", "", name).strip()


def bat_text(s):
    """Text fuer echo-Zeilen in .bat entschaerfen."""
    s = s.replace("%", "%%")
    return re.sub(r"([\^&|<>()])", r"^\1", s)


def bat_pfad(p):
    return p.replace("%", "%%")


def frage(text, erlaubt, standard, enter_ok=False):
    """Konsolen-Abfrage. Ohne Tastatur (z.B. Aufgabenplaner) wird der Standard genommen."""
    if not sys.stdin or not sys.stdin.isatty():
        if standard is None:
            return None                          # Aufrufer entscheidet (z.B. System ueberspringen)
        log("  (keine Eingabe moeglich - nehme '%s')" % standard)
        return standard
    while True:
        a = input(text).strip().lower()
        if not a:
            if standard is not None:
                return standard
            if enter_ok:
                return ""
            print("  Bitte eingeben: " + ", ".join(erlaubt))
            continue
        if a in erlaubt:
            return a
        print("  Bitte eingeben: " + ", ".join(erlaubt))


# ------------------------------------------------------------------ Grundlagen
def lies_pfade():
    """[Paths] aus paths.ini im Tools-Hauptordner (oder im Skriptordner) -> {schluessel klein: wert}."""
    werte = {}
    for ordner in (os.path.dirname(SKRIPTDIR), SKRIPTDIR):
        p = ci_child(ordner, PFADE_DATEI)
        if not p:
            continue
        with open(p, "r", encoding="utf-8-sig", errors="replace") as f:
            for z in f:
                z = z.strip()
                if not z or z.startswith(";") or z.startswith("#") or z.startswith("["):
                    continue
                if "=" in z:
                    k, v = z.split("=", 1)
                    werte[k.strip().lower()] = v.strip().rstrip("\\/")
        break
    return werte


def finde_qp(arg):
    if arg:
        return arg
    p = SKRIPTDIR
    for _ in range(6):
        dats = ci_child(p, "dats")
        if dats and ci_child(dats, "emulators.ini"):
            return p
        neu = os.path.dirname(p)
        if neu == p:
            break
        p = neu
    return lies_pfade().get("qpdir", "")


def lies_emulatoren(ini):
    sys_von = {}
    sek = None
    with open(ini, "r", encoding=LATIN1, errors="replace") as f:
        for z in f:
            z = z.rstrip("\r\n")
            m = re.match(r"^\s*\[(.+)\]\s*$", z)
            if m:
                sek = m.group(1)
                continue
            m = re.match(r"^\s*system\s*=\s*(.*?)\s*$", z, re.I)
            if sek and m:
                sys_von[sek] = m.group(1)
    return sys_von


def suche_datei(name):
    qp = [SKRIPTDIR, os.path.join(os.path.dirname(SKRIPTDIR), "Softlinks_QP_ES"),
          os.path.join(QPDIR, "Softlinks_QP_ES")]
    for ordner in qp:
        p = ci_child(ordner, name)
        if p:
            return p
    return None


def lies_zuordnung():
    pfad = suche_datei(ZUORDNUNG)
    es = {}
    if not pfad:
        return es, None
    with open(pfad, "r", encoding="utf-8-sig", newline="") as f:
        for z in csv.DictReader(f, delimiter=";"):
            e = (z.get("ES_name") or "").strip()
            if not e:
                continue
            neu = (z.get("QP_name") or z.get("QP_neu") or "").strip()   # QP_neu: older column name
            alt = (z.get("QP_alt") or "").strip()
            if neu:
                es[neu] = e
            if alt:
                es.setdefault(alt, e)
    return es, pfad


def lies_ssids():
    pfad = ci_child(SKRIPTDIR, SS_IDS)
    ids = {}
    if not pfad:
        return ids, None
    with open(pfad, "r", encoding="utf-8-sig", newline="") as f:
        for z in csv.DictReader(f, delimiter=";"):
            e = (z.get("ES_name") or "").strip()
            i = (z.get("SS_ID") or "").strip()
            if e and i.isdigit():
                ids[e] = int(i)
    return ids, pfad


def lies_liste(arg):
    """Liefert (Eintraege, Quelle). Leere Scraping-Liste -> Softlinks-Liste."""
    def eintraege(pfad):
        if not pfad or not os.path.isfile(pfad):
            return []
        with open(pfad, "r", encoding="utf-8-sig", errors="replace") as f:
            return [z.strip().strip("\\/") for z in f
                    if z.strip() and not z.strip().startswith("#")]
    if arg:
        return eintraege(arg), arg
    p1 = ci_child(SKRIPTDIR, LISTE_SCRAPING)
    e = eintraege(p1)
    if e:
        return e, p1
    p2 = suche_datei(LISTE_SOFTLINKS)
    return eintraege(p2), p2


def lies_romdata(dat):
    r = {"spiel": "", "emulator": "", "romdir": "", "anzahl": 0, "fehler": ""}
    erste = None
    with open(dat, "r", encoding=LATIN1, errors="replace") as f:
        for z in f:
            fl = z.rstrip("\r\n").split(TRENNER)
            if len(fl) >= 6 and fl[4].strip():
                r["anzahl"] += 1
                if erste is None:
                    erste = fl
    if not erste:
        r["fehler"] = "keine Spielzeile in der ROMData.dat"
        return r
    r["spiel"], r["emulator"] = erste[0], erste[5]
    r["romdir"] = re.sub(r"[\\/][^\\/]*$", "", erste[4].strip())
    return r


# ------------------------------------------------------------------ ES-DE gamelist
def finde_gamelist(esdir, es):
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
    kand = [os.path.join(esdir, "ES-DE", "gamelists", es, "gamelist.xml"),
            os.path.join(roms, es, "gamelist.xml")]
    vorhanden = [k for k in kand if os.path.isfile(k)]
    if not vorhanden:
        return None, kand
    vorhanden.sort(key=lambda p: os.path.getmtime(p), reverse=True)   # neueste gewinnt
    return vorhanden[0], kand


# ------------------------------------------------------------------ History-Ordner
def history_datei(ordner):
    return ci_child(ordner, "History.dat")


def finde_history(qp, eintrag, qp_system, set_name=""):
    """Gibt (Ordner|None, Art, Kandidaten) zurueck.
    Art: 'exakt' | 'aehnlich' | 'mehrdeutig' | 'keiner'"""
    hroot = ci_child(qp, "history")
    if not hroot or not os.path.isdir(hroot):
        return None, "keiner", []
    teile = split_teile(eintrag)
    letzter = teile[-1]
    namen = [("%s %s" % (set_name, qp_system)).strip() if (set_name and qp_system) else "",
             eintrag.replace("\\", os.sep).replace("/", os.sep), letzter, qp_system, ohne_jahr(letzter)]
    for n in namen:
        if not n:
            continue
        p = os.path.join(hroot, n)
        if os.path.isdir(p) and history_datei(p):
            return p, "exakt", []
    # alle Ordner mit History.dat (Tiefe <= 3)
    alle = []
    for wurzel, dirs, dateien in os.walk(hroot):
        tiefe = os.path.relpath(wurzel, hroot).count(os.sep) + (0 if wurzel == hroot else 1)
        if tiefe > 3:
            dirs[:] = []
            continue
        if wurzel != hroot and any(d.lower() == "history.dat" for d in dateien):
            alle.append(wurzel)
    schluessel = [k for k in (norm(ohne_jahr(letzter)), norm(qp_system)) if len(k) >= 4]
    bewertet = []
    for ordner in alle:
        nf = norm(os.path.basename(ordner))
        s = 0
        for k in schluessel:
            if k == nf:
                s = max(s, 100)
            elif k in nf:
                s = max(s, 80 - min(30, len(nf) - len(k)))
            elif len(nf) >= 4 and nf in k:
                s = max(s, 60)
        if s:
            bewertet.append((s, ordner))
    bewertet.sort(key=lambda t: (-t[0], t[1]))
    if not bewertet:
        return None, "keiner", []
    top = [o for s, o in bewertet if s == bewertet[0][0]]
    if len(top) == 1:
        return top[0], "aehnlich", [o for s, o in bewertet[:5]]
    return None, "mehrdeutig", [o for s, o in bewertet[:8]]


def zaehle_history(datei):
    try:
        with open(datei, "r", encoding=LATIN1, errors="replace") as f:
            return sum(1 for z in f if z.startswith("$info="))
    except OSError:
        return 0


# ------------------------------------------------------------------ Vorlage anpassen
def passe_vorlage_an(text, source_mode, ss_id, history_mode):
    hinweise = []

    def setze(muster, zeile, text):
        neu, n = re.subn(muster, lambda m: zeile, text, count=1, flags=re.M)
        if n == 0:
            hinweise.append("Zeile nicht gefunden: " + zeile.split("=")[0].strip())
        return neu

    text = setze(r"^SOURCE_MODE\s*=[^\r\n]*", 'SOURCE_MODE = "%s"' % source_mode, text)
    text = setze(r"^SS_SYSTEM_ID\s*=[^\r\n]*", "SS_SYSTEM_ID = %d" % ss_id, text)
    text = setze(r"^HISTORY_MODE\s*=[^\r\n]*", 'HISTORY_MODE = "%s"' % history_mode, text)
    return text, hinweise


def sichere_vorhandene(pfad, sicher_dir):
    if os.path.exists(pfad):
        os.makedirs(sicher_dir, exist_ok=True)
        shutil.copy2(pfad, os.path.join(sicher_dir, os.path.basename(pfad)))


# ------------------------------------------------------------------ main
def main():
    global QPDIR
    ap = argparse.ArgumentParser(description="Arbeitsordner fuer fill_quickplay vorbereiten")
    ap.add_argument("--ausfuehren", action="store_true", help="Ordner und Batch wirklich anlegen (sonst Testlauf)")
    ap.add_argument("--history", choices=["fragen", "merge", "neu"], default="fragen",
                    help="Umgang mit vorhandener History.dat (Standard: fragen)")
    ap.add_argument("--qp", help="QuickPlay-Ordner")
    ap.add_argument("--es", help="EmulationStation-Ordner")
    ap.add_argument("--liste", help="andere Liste statt Systeme_fuer_Scraping.txt")
    ap.add_argument("--ordner", help="nur diesen einen Eintrag (relativ zu <QP>\\data) statt der Liste")
    ap.add_argument("--oeffnen", action="store_true",
                    help="anlegen und den Arbeitsordner danach im Explorer oeffnen (fuer den Start aus QuickPlay)")
    args = ap.parse_args()
    if args.oeffnen:
        args.ausfuehren = True
    modus = "AUSFUEHREN" if args.ausfuehren else "TESTLAUF"
    QPDIR = finde_qp(args.qp)
    esdir = args.es or lies_pfade().get("esdir", "")
    if not QPDIR:
        abbruch("QuickPlay-Ordner nicht gefunden (Skript liegt nicht unter <QuickPlay>\\tools; "
                "sonst in paths.ini QPDir= eintragen)", modus)

    log("=== Scraping QP - %s - %s ===" % (modus, datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")))
    datadir = ci_child(QPDIR, "data") or os.path.join(QPDIR, "data")
    emu_ini = os.path.join(ci_child(QPDIR, "dats") or os.path.join(QPDIR, "dats"), "emulators.ini")
    vorlage = os.path.join(SKRIPTDIR, VORLAGE)
    for p in (datadir, emu_ini):
        if not os.path.exists(p):
            abbruch("fehlt: " + p, modus)
    if not os.path.isfile(vorlage):
        abbruch("Vorlage fehlt: %s (bitte fill_quickplay_v9.py in den Skriptordner legen)" % vorlage, modus)
    log("QP          : " + QPDIR)
    log("ES          : " + (esdir or "(nicht gesetzt - paths.ini ESDir=, gamelist.xml wird nicht gesucht)"))

    emusys = lies_emulatoren(emu_ini)
    zuord, zpfad = lies_zuordnung()
    if not zuord:
        abbruch("%s nicht gefunden (gesucht im Skriptordner und in Softlinks_QP_ES)" % ZUORDNUNG, modus)
    ssids, ssp = lies_ssids()
    log("Zuordnung   : " + zpfad)
    log("SS-IDs      : %s (%d Systeme)" % (ssp or "FEHLT - SS_SYSTEM_ID bleibt 0", len(ssids)))

    if args.ordner:
        liste, lquelle = [args.ordner.strip().strip("\\/")], "Parameter --ordner"
    else:
        liste, lquelle = lies_liste(args.liste)
    if not liste:
        abbruch("Keine Eintraege. Bitte Systeme in %s eintragen (Softlinks-Liste ebenfalls leer/nicht gefunden)."
                % LISTE_SCRAPING, modus)
    log("Liste       : %s  (%d Eintraege)" % (lquelle, len(liste)))
    if not args.ausfuehren:
        log("Testlauf - es wird nichts angelegt.")

    # eindeutige Arbeitsordner-Namen
    letzte = [split_teile(e)[-1] for e in liste]
    arbeitsnamen = []
    for e, l in zip(liste, letzte):
        if letzte.count(l) > 1 and len(split_teile(e)) > 1:
            arbeitsnamen.append(sicherer_name(" - ".join(split_teile(e)[-2:])))
        else:
            arbeitsnamen.append(sicherer_name(l))

    state = {"alle": None}
    batch = []
    ok = 0
    for eintrag, aname in zip(liste, arbeitsnamen):
        log("\n### " + eintrag, ausgabe=True)
        ordner = os.path.join(datadir, eintrag.replace("\\", os.sep))
        if not os.path.isdir(ordner):
            kand = []
            ziel = split_teile(eintrag)[-1].lower()
            for w, dirs, _ in os.walk(datadir):
                kand += [os.path.join(w, d) for d in dirs if d.lower() == ziel]
            if len(kand) != 1:
                log("  FEHLER: Ordner nicht gefunden oder nicht eindeutig (%d Treffer)" % len(kand))
                continue
            ordner = kand[0]
        dat = ci_child(ordner, "ROMData.dat")
        if not dat:
            log("  UEBERSPRUNGEN: keine ROMData.dat in " + ordner)
            continue
        r = lies_romdata(dat)
        if r["fehler"]:
            log("  UEBERSPRUNGEN: " + r["fehler"])
            continue
        qp_system = emusys.get(r["emulator"], "")
        es = zuord.get(qp_system, "")
        log("  Daten        : %s  (%d Spiele)" % (ordner, r["anzahl"]))
        log("  Spiel/Emul.  : %s / %s" % (r["spiel"], r["emulator"]))
        if not qp_system:
            log("  HINWEIS      : Emulator '%s' nicht in emulators.ini - System unbekannt" % r["emulator"])
        log("  System       : %s  ->  ES: %s" % (qp_system or "?", es or "(kein ES-Name)"))
        set_name = finde_set(r["romdir"])
        log("  Set          : %s  (aus ROM-Pfad %s)" % (set_name or "unbekannt", r["romdir"]))

        # ScreenScraper-ID
        ss_id = ssids.get(es, 0) if es else 0
        if ss_id:
            log("  SS-System-ID : %d" % ss_id)
        else:
            log("  SS-System-ID : unbekannt - SS_SYSTEM_ID bleibt 0 (Suche ohne Systemangabe, ungenauer)")

        # gamelist.xml
        gl, kand = (None, [])
        if es and esdir:
            gl, kand = finde_gamelist(esdir, es)
        if gl:
            log("  gamelist.xml : " + gl)
            source_mode = "xml_then_screenscraper"
        else:
            log("  gamelist.xml : nicht gefunden%s - nur ScreenScraper" %
                (" (gesucht: " + "; ".join(kand) + ")" if kand else ""))
            source_mode = "screenscraper"

        # History-Ordner
        hdir, art, kandidaten = finde_history(QPDIR, eintrag, qp_system, set_name)
        hroot = ci_child(QPDIR, "history") or os.path.join(QPDIR, "history")
        if art == "exakt":
            log("  History      : %s  (Name passt)" % hdir)
        elif art in ("aehnlich", "mehrdeutig"):
            if art == "aehnlich":
                log("  History      : %s  (aehnlicher Name - bitte bestaetigen)" % hdir)
            else:
                log("  History      : mehrere aehnliche Ordner:")
                for i, k in enumerate(kandidaten, 1):
                    log("      %d) %s" % (i, k))
            if args.ausfuehren:
                if art == "aehnlich":
                    a = frage("  Diesen History-Ordner verwenden? [J]a / [N]ein, neu anlegen: ", ("j", "n"), None)
                    if a is None:
                        log("  UEBERSPRUNGEN: History-Ordner unklar und keine Eingabe moeglich - "
                            "bitte Scraping_AUSFUEHREN.bat im Fenster starten und die Frage beantworten.")
                        continue
                    if a != "j":
                        hdir = None
                else:
                    a = frage("  Nummer waehlen oder Enter fuer neuen Ordner: ",
                              tuple(str(i) for i in range(1, len(kandidaten) + 1)), None, enter_ok=True)
                    if a is None:
                        log("  UEBERSPRUNGEN: History-Ordner mehrdeutig und keine Eingabe moeglich - "
                            "bitte Scraping_AUSFUEHREN.bat im Fenster starten und waehlen.")
                        continue
                    hdir = kandidaten[int(a) - 1] if a else None
                log("  -> " + (hdir if hdir else "neuer History-Ordner"))
            else:
                if art == "mehrdeutig":
                    hdir = None
        if art == "keiner":
            log("  History      : kein passender Ordner gefunden")
        neu_ordner = False
        if not hdir:
            neu_ordner = True
            if qp_system:
                neuname = ("%s %s" % (set_name, qp_system)).strip()      # z.B. "No-Intro Sega Genesis 32X"
            else:
                neuname = split_teile(eintrag)[-1]
            hdir = os.path.join(hroot, sicherer_name(neuname))
            log("  History neu  : %s  (wird von der Batch angelegt)" % hdir)

        hvorhanden = None if neu_ordner else history_datei(hdir)
        history_modus = "merge"
        if hvorhanden:
            n = zaehle_history(hvorhanden)
            log("  History.dat  : vorhanden, %d Eintraege" % n)
            if args.history in ("merge", "neu"):
                history_modus = args.history
            elif state["alle"]:
                history_modus = state["alle"]
            elif args.ausfuehren:
                a = frage("  Vorhandene History.dat: [M]erge (nur Neues anhaengen), [N]eu erstellen, "
                          "[AM] immer merge, [AN] immer neu: ", ("m", "n", "am", "an"), "m")
                if a in ("am", "an"):
                    state["alle"] = "merge" if a == "am" else "neu"
                    history_modus = state["alle"]
                else:
                    history_modus = "merge" if a == "m" else "neu"
            else:
                log("               (im Ausfuehren-Lauf wird gefragt: merge oder neu)")
            log("  History-Modus: %s" % ("merge - vorhandene Eintraege bleiben, nur Neues kommt dazu"
                                         if history_modus == "merge"
                                         else "neu - History.dat wird komplett neu erzeugt (alte wird gesichert)"))

        # Arbeitsordner
        arbeit = os.path.join(SKRIPTDIR, aname)
        log("  Arbeitsordner: " + arbeit)
        if args.ausfuehren:
            os.makedirs(arbeit, exist_ok=True)
            sicher = os.path.join(arbeit, "_vorher_" + STAMP)
            # ROMData.dat
            ziel = os.path.join(arbeit, "ROMData.dat")
            sichere_vorhandene(ziel, sicher)
            shutil.copy2(dat, ziel)
            # gamelist.xml
            gz = os.path.join(arbeit, "gamelist.xml")
            if gl:
                sichere_vorhandene(gz, sicher)
                shutil.copy2(gl, gz)
            # History.dat
            hz = os.path.join(arbeit, "History.dat")
            if hvorhanden and history_modus == "merge":
                sichere_vorhandene(hz, sicher)
                shutil.copy2(hvorhanden, hz)
            # Vorlage
            with open(vorlage, "rb") as f:
                roh = f.read().decode("utf-8", errors="surrogateescape")
            neu_text, hinweise = passe_vorlage_an(
                roh, source_mode, ss_id, "merge" if history_modus == "merge" else "rebuild")
            for h in hinweise:
                log("  WARNUNG Vorlage: " + h)
            vz = os.path.join(arbeit, VORLAGE)
            sichere_vorhandene(vz, sicher)
            with open(vz, "wb") as f:
                f.write(neu_text.encode("utf-8", errors="surrogateescape"))
            # Info
            with open(os.path.join(arbeit, "_info.txt"), "w", encoding="utf-8") as f:
                f.write("Eintrag      : %s\nQP-Daten     : %s\nSystem       : %s\nES-Name      : %s\n"
                        "SS-System-ID : %s\ngamelist.xml : %s\nHistory-Ziel : %s\nHistory-Modus: %s\n"
                        "Erzeugt      : %s\n" % (eintrag, ordner, qp_system, es, ss_id or "-", gl or "-",
                                                  hdir, history_modus, STAMP))
                f.write(INFO_ANLEITUNG)
                if neu_ordner:
                    f.write("\nACHTUNG: Der History-Ordner ist neu. Nach dem Zurueckkopieren einmal in\n"
                            "QuickPlay dem System zuweisen: %s\n" % hdir)
            log("  angelegt     : ROMData.dat%s%s, %s" % (", gamelist.xml" if gl else "",
                                                        ", History.dat" if (hvorhanden and history_modus == "merge") else "",
                                                        VORLAGE))
        batch.append({"name": eintrag, "arbeit": arbeit, "daten": ordner, "rom_ziel": dat,
                      "hdir": hdir, "hneu": neu_ordner})
        ok += 1

    log("\n%d von %d Eintraegen vorbereitet." % (ok, len(liste)))
    if args.ausfuehren and batch:
        for e in batch:
            bpfad = os.path.join(e["arbeit"], "Zurueckkopieren.bat")
            schreibe_batch(bpfad, e)
            log("Batch        : " + bpfad)
        log("Naechste Schritte: in jedem Arbeitsordner fill_quickplay_v9.py starten, QuickPlay schliessen,")
        log("                  dann dort Zurueckkopieren.bat ausfuehren.")
    elif not args.ausfuehren:
        log("Testlauf beendet. Zum Anlegen: Scraping_AUSFUEHREN.bat")
    if args.oeffnen:
        for e in batch:
            log("Oeffne Arbeitsordner: " + e["arbeit"])
            if hasattr(os, "startfile"):
                os.startfile(e["arbeit"])
    print("Log: " + log_speichern(modus))


def schreibe_batch(pfad, e):
    """Zurueckkopier-Batch im Arbeitsordner (Quellen relativ zu %~dp0, Ziele absolut)."""
    rz = e["rom_ziel"]
    hz = os.path.join(e["hdir"], "History.dat")
    z = ["@echo off",
         "chcp 65001 >nul",
         "rem Erzeugt von Scraping_QP.py am " + datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
         "rem " + e["name"],
         "rem Kopiert die bearbeitete ROMData.dat und History.dat dieses Ordners zurueck nach QuickPlay.",
         "rem Vorhandene, abweichende Dateien werden vorher nach Backup_<Zeit> in diesem Ordner gesichert.",
         "",
         "tasklist /FI \"IMAGENAME eq QP.exe\" 2>NUL | find /I \"QP.exe\" >NUL",
         "if not errorlevel 1 goto :qp_laeuft",
         "set TS=",
         "for /f %%i in ('powershell -NoProfile -Command \"Get-Date -Format yyyyMMdd_HHmmss\" 2^>nul') do set TS=%%i",
         "if \"%TS%\"==\"\" set TS=%RANDOM%",
         "set \"BK=%~dp0Backup_%TS%\"",
         "",
         "echo.",
         "echo === %s" % bat_text(e["name"]),
         'call :kopiere "%%~dp0ROMData.dat" "%s" "%%BK%%"' % bat_pfad(rz),
         'if not exist "%s" mkdir "%s"' % (bat_pfad(e["hdir"]), bat_pfad(e["hdir"])),
         'call :kopiere "%%~dp0History.dat" "%s" "%%BK%%"' % bat_pfad(hz),
         "",
         "echo.",
         "echo Fertig. Sicherungen (falls noetig): %BK%",
         "pause",
         "exit /b 0",
         "",
         ":qp_laeuft",
         "echo QuickPlay laeuft noch. Bitte zuerst beenden, sonst werden die Dateien beim Schliessen ueberschrieben.",
         "pause",
         "exit /b 1",
         "",
         ":kopiere",
         "rem %~1 = Quelle (Arbeitsordner), %~2 = Ziel (QuickPlay), %~3 = Sicherungsordner",
         'if not exist "%~1" goto :k_quelle_fehlt',
         'if not exist "%~2" goto :k_kopieren',
         'fc /b "%~1" "%~2" >nul 2>&1',
         "if not errorlevel 1 goto :k_gleich",
         'mkdir "%~3" 2>nul',
         'copy /Y "%~2" "%~3\\" >nul',
         ":k_kopieren",
         'copy /Y "%~1" "%~2" >nul',
         "if errorlevel 1 goto :k_fehler",
         "echo   kopiert: %~2",
         "exit /b 0",
         ":k_gleich",
         "echo   unveraendert, nicht kopiert (fill_quickplay schon gelaufen?): %~2",
         "exit /b 0",
         ":k_fehler",
         "echo   FEHLER beim Kopieren nach: %~2",
         "exit /b 1",
         ":k_quelle_fehlt",
         "echo   uebersprungen - Quelle fehlt: %~1",
         "exit /b 0",
         ""]
    with open(pfad, "w", encoding="utf-8", newline="") as f:
        f.write("\r\n".join(z))


if __name__ == "__main__":
    QPDIR = ""
    try:
        main()
    except KeyboardInterrupt:
        print("\nAbgebrochen.")
        sys.exit(130)
