# Recomp Studio

Un'app per Mac Apple Silicon che usa [Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework)
senza Terminale. Prende la tua copia di un gioco Windows, la ricompila in un'app nativa ARM64 con una barra di progresso,
mette tutto in una cartella ordinata e prepara un pacchetto con cui Claude Code (app desktop) può sistemare bug e
ottimizzare il gioco.

![Il gioco](docs/screenshots/build.png)

## Scarica e installa

1. **[Scarica `RecompStudio.dmg`](https://github.com/francesco2011-source/porting-test/releases/latest)** dall'ultima
   Release.
2. Apri il `.dmg` e trascina **Recomp Studio** su **Applicazioni**.
3. La prima volta: in Applicazioni fai clic destro su Recomp Studio › **Apri** › **Apri**. L'app non è firmata con un
   account sviluppatore Apple; se macOS non mostra «Apri», vai in Impostazioni di Sistema › Privacy e sicurezza ›
   **Apri comunque**.
4. Nella pagina **Configurazione** premi **Installa tutto**.

**Già dentro l'app:** il motore di Recomp Studio, Python 3.13 con capstone e lief, e il Recomp-Framework
**originale, senza nessuna modifica**: Recomp Studio è solo un'interfaccia. La prima configurazione non scarica né
Python né il framework; il framework si aggiorna da GitHub quando c'è rete e resta sempre identico all'originale.
Anche Claude Code lo legge ma non lo modifica: le correzioni di ogni gioco stanno nella sua cartella `Sorgente/`.

**Cosa installa macOS a parte:** gli strumenti per sviluppatori di Apple (compilatore, `make`, `git`), con la sua
finestra, aperta dall'app. Solo per i giochi Vulkan servono anche Homebrew e il Vulkan SDK; 7-Zip/innoextract (per gli
installer) e OpenSSL sono facoltativi. Tutto si installa dalla pagina Configurazione.

Requisiti: Mac con Apple Silicon, macOS 14 o successivo (il runtime Windows del framework richiede macOS 26).

## Come si usa

A sinistra: **Configurazione** e i tuoi giochi. A destra la pagina del gioco, con una barra che dice a che punto sei
(Analisi → Build ARM64 → Errori → Claude Code → Prova).

1. **Aggiungi gioco** (+): trascina la cartella del gioco, il suo `.exe` o anche l'**installer** (NSIS, Inno Setup:
   lo apre senza eseguirlo). Recomp Studio trova l'eseguibile e le DLL da tradurre e mostra il **report di
   fattibilità**: verdetto, punteggio, grafica, protezioni, funzioni Windows già supportate. Poi **Genera progetto**.
2. **Compila**: un pulsante e una barra con passaggio, percentuale e tempo rimanente. Poi *Gioca* o **Prova e
   raccogli i bug** (45 secondi di gioco, confrontati con la prova precedente).
3. **Errori**: build e prove spiegate in italiano, con suggerimento, crash report e righe di log.
4. **Claude Code**: apri la cartella del gioco in Claude Code Desktop e incolla «Leggi Claude/ATTIVITA.md e inizia.»
   (il pulsante *Copia* la mette negli appunti). Claude corregge, ricompila e prova da solo.

| | |
|---|---|
| ![Configurazione](docs/screenshots/setup.png) | ![Nuovo gioco](docs/screenshots/newgame.png) |
| ![Compilazione in corso](docs/screenshots/building.png) | ![Errori](docs/screenshots/errors.png) |
| ![Claude Code](docs/screenshots/claude.png) | ![Report](docs/screenshots/report.png) |

## La cartella del gioco

`~/RecompStudio/Giochi/<Gioco>/`:

```
<Gioco>.app        il gioco, pronto da aprire
CLAUDE.md          istruzioni per Claude Code (stato, problemi principali, dove correggere, regole)
LEGGIMI.md         cosa c'è nella cartella
Claude/            ATTIVITA.md (obiettivo), NOTE.md (diario di Claude), STORICO.md (tutte le prove),
                   PROPOSTE_FRAMEWORK.md (modifiche al framework che Claude propone, mai applicate da sole)
Errori/            ERRORI.md (problemi spiegati), build.json, test.json
Log/               build.log, test/<ora>/ (log della prova, crash report, frame catturato)
Report/            fattibilita.md, analisi.json
Sorgente/          Makefile, game.c, fix.c (correzioni di Claude), compat.c, native.txt, patches.txt, ./rs, gen/, build/
Framework/         collegamento a Recomp-Framework (traduttore e runtime, originale, sola lettura)
.claude/           permessi per Claude Code
```

La cartella è un repository git: ogni modifica di Claude si può vedere e annullare.

## La repository

```
app/          l'app SwiftUI (Package.swift, Sources/RecompStudio/, Resources/: Info.plist e icona)
engine/       il motore Python: analisi, progetto, build, prove, errori, pacchetto per Claude
scripts/      build_app.sh, make_dmg.sh, bundle_python.sh, bundle_framework.sh
scripts/install/   installazione degli strumenti (usata dalla Configurazione)
tests/        fixture/ (gioco di esempio per la prova dell'interfaccia), experiments/ (giochi open source)
docs/         screenshot e documentazione tecnica
.github/workflows/  app.yml (app, .dmg, Release), experiments.yml (giochi open source, avvio manuale)
```

Ogni push su `main` che tocca l'app crea una nuova Release con il `.dmg`. Per compilarla sul tuo Mac:
`scripts/build_app.sh --full --install` (servono gli strumenti per sviluppatori di Apple).

Dettagli tecnici, esperimenti e limiti: [docs/SVILUPPO.md](docs/SVILUPPO.md).

Il codice generato dai giochi non va mai messo in questa repository: i giochi e i loro file restano dei rispettivi
proprietari.
