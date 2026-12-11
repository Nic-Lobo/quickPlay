SCRAPING QP - prepares work folders for fill_quickplay_v9.py
=====================================================================

INSTALLATION
  The folder is <QuickPlay>\tools\Scraping QP\.
  Requirement: Python 3 (py or python in the PATH).
  The QuickPlay folder is found automatically (folder with dats\emulators.ini further up).
  Local paths are set in <QuickPlay>\tools\paths.ini, section [Paths]:
    ESDir=<ES-DE folder> (for the gamelist.xml), QPDir= only if QuickPlay is not found.
  system_name_mapping.csv and systems_for_softlinks.txt are searched in the
  Softlinks_QP_ES folder next to this one (or here in the script folder).

FROM QUICKPLAY (Tools tab)
  Tool: path tools\Scraping QP\scraping_tool.bat, Supports Parameters on,
  parameter: "%ROMDATA%".
  Select a list in QuickPlay, double-click the tool: it creates the work folder for
  exactly this list (with the usual questions) and opens it in Explorer. There you see
  whether a gamelist.xml from ES-DE is included, and you go on by hand:
  start fill_quickplay_v9.py, then close QuickPlay and run copy_back.bat.

STEPS
  1. Enter the systems in systems_for_scraping.txt (one folder per line, relative to QP\data,
     e.g.  Console\1990 - Philips CD-I). If the list is empty, systems_for_softlinks.txt is used.
  2. scraping_test.bat   -> shows what would happen (changes nothing)
  3. scraping_run.bat    -> creates one work folder per entry (with its own copy_back.bat)
  4. start fill_quickplay_v9.py in each work folder
  5. close QuickPlay, start copy_back.bat in the work folder

WHAT IS IN THE WORK FOLDER  (name = last part of the list entry)
  fill_quickplay_v9.py   copy of the template, adjusted:
                           SS_SYSTEM_ID   from ScreenScraper_IDs.csv (by the ES name)
                           SOURCE_MODE    xml_then_screenscraper (if there is a gamelist.xml), else screenscraper
                           HISTORY_MODE   merge or rebuild (depending on the answer, see below)
                         All other settings (login data etc.) come unchanged from the template.
  gamelist.xml           from ES-DE (ES-DE\gamelists\<es name>\ or the ROM folder, the newer one wins)
  ROMData.dat            copy from QP\data\<entry>
  History.dat            copy of the existing History.dat (only with "merge")
  copy_back.bat          copies ROMData.dat and History.dat of this system back to QuickPlay
  _info.txt              where the files are copied back to later
  If a work folder is created again, existing files are backed up to _before_<time>.

HOW THE SYSTEM NAME IS FOUND
  First game line of the ROMData.dat -> emulator -> emulators.ini (system=) -> system_name_mapping.csv
  (QP_name) -> ES short name (e.g. cdimono1) -> ScreenScraper_IDs.csv (SS ID).

HISTORY FOLDER (QP\history\...)
  1. The same name as "<set> <QP system name>", the list entry, its last part, the QP system name
     or the name without the year, and the folder contains a History.dat -> "name matches", used without asking.
  2. Otherwise all history folders are searched for a similar name (e.g. "Redump Philips CDI"
     for "1990 - Philips CD-I"). One match: question Y/N. Several: choose by number.
  3. Nothing found (or N): new folder QP\history\<set> <QP system name>,
     e.g. "No-Intro Sega Genesis 32X". The set is read from the ROM path as for the softlinks
     (Good, No-Intro, TOSEC; also Redump). If no set is found, the folder is named after the system only.
  The new folder must then be assigned to the system once in QuickPlay.
  If a similar folder is not unique and no input is possible (e.g. Task Scheduler),
  the system is skipped so that no duplicate folders are created.

EXISTING HISTORY.DAT
  The script asks for each system:  [M]erge  [N]ew  [AM] always merge  [AN] always new
    merge : the existing History.dat is copied into the work folder, fill_quickplay only adds new entries
    new   : fill_quickplay builds the History.dat completely new (the old one is backed up when copying back)
  Without asking: scraping_run.bat --history merge   (or --history new)

COPYING BACK (copy_back.bat in the work folder)
  - stops while QP.exe is running (otherwise QuickPlay overwrites the files when it closes)
  - copies ROMData.dat   -> QP\data\<entry>\ROMData.dat
  - copies History.dat   -> QP\history\<folder>\History.dat (the folder is created if needed)
  - files that already exist in the target and differ are backed up to Backup_<time> in the
    work folder first
  - files that are identical to the target (fill_quickplay has not run yet) are skipped

SCREENSCRAPER IDS
  ScreenScraper_IDs.csv (ES_name;SS_ID;Name;Source) contains the ES systems of the mapping.
  Sources: Skyscraper platforms_idmap.csv, ES-DE source code, RetroDECK ES-DE guide.
  Only one source existed for: gx4000 (87), dos (135), odyssey2 (104), crvision (241).
  If a match is wrong, correct the number in the CSV.

UNDO
  Backups are in the work folder under Backup_<time>\ (ROMData.dat, History.dat).
  scraping_qp.py only changes files in the script folder; QuickPlay files are changed only by copy_back.bat.
