# Recomp Studio

Un'app per Mac Apple Silicon che usa [Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework)
senza Terminale. Prende la tua copia di un gioco, la ricompila in un'app nativa con una barra di progresso, mette tutto
in una cartella ordinata e prepara un pacchetto con cui Claude Code (app desktop) può sistemare bug e ottimizzare il
gioco.

## Installazione

Scarica l'artifact `RecompStudio` dall'ultima esecuzione di *Recomp Studio (macOS app)* nella scheda **Actions** della
repo, estrai lo zip e sposta *Recomp Studio.app* in Applicazioni. L'app non è firmata da Apple: la prima volta apri
Impostazioni di Sistema › Privacy e sicurezza › **Apri comunque**.

Per compilarla tu (servono gli strumenti per sviluppatori di Apple): `cd RecompStudio && ./build_app.sh --install`.

## Come si usa

![Il gioco](docs/screenshots/build.png)

A sinistra: **Configurazione** e i tuoi giochi. A destra la pagina del gioco, con una barra che dice a che punto sei
(Analisi → Build ARM64 → Errori → Claude Code → Prova) e cinque schede.

1. **Configurazione** — controlla cosa serve e lo installa con **Installa tutto** (strumenti di Apple, Homebrew,
   Python, framework, strumenti e SDK Vulkan), con barra di progresso. Quando serve, macOS chiede la password.
2. **Aggiungi gioco** (+) — trascina la cartella del gioco, il suo `.exe`, l'app Mac o anche l'**installer**
   (NSIS, Inno Setup: lo apre senza eseguirlo, con 7-Zip/innoextract). Recomp Studio trova l'eseguibile, le DLL del
   gioco da tradurre insieme a lui, e mostra il **report di fattibilità**: verdetto, punteggio, grafica, protezioni, funzioni Windows già
   supportate. Poi **Genera progetto**.
3. **Compila** — un pulsante e una barra con passaggio, percentuale e tempo rimanente: driver Vulkan (solo la prima
   volta), traduzione, compilazione ARM64, app nella cartella del gioco. Poi *Gioca* o **Prova e raccogli i bug**
   (45 secondi di gioco, con confronto rispetto alla prova precedente).
4. **Errori** — build e prove spiegate in italiano, con suggerimento e righe di log.
5. **Claude Code** — apri la cartella del gioco in Claude Code Desktop e incolla «Leggi Claude/ATTIVITA.md e
   inizia.» (il pulsante *Copia* la mette negli appunti). Claude corregge, ricompila e prova da solo; tu torni qui e
   premi Compila.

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
Claude/            ATTIVITA.md (obiettivo), NOTE.md (diario di Claude), STORICO.md (tutte le prove)
Errori/            ERRORI.md (problemi spiegati), build.json, test.json
Log/               build.log, test/<ora>/ (log della prova, frame catturato)
Report/            fattibilita.md, analisi.json
Sorgente/          Makefile, game.c, native.txt, patches.txt, ./rs, gen/, build/
Framework/         collegamento a Recomp-Framework (traduttore e runtime)
.claude/           permessi per Claude Code: ./rs e make sì, make clean e i file del gioco no
```

Pacchetto ed errori si aggiornano dopo ogni build e ogni prova. La cartella è un repository git: ogni modifica di
Claude si può vedere e annullare.

## Cosa aggiunge al framework

- **DLL del gioco** tradotte insieme all'exe (`MODULE_RULES`), con indirizzi calcolati da sé; le DLL di soli dati
  (es. `icudt78.dll` di ICU) vengono incorporate nell'app invece che tradotte.
- **`Sorgente/compat.c`**, generato a ogni build dagli import del gioco: il C runtime `msvcrt.dll` dei giochi compilati
  con MinGW (inoltrato all'UCRT del runtime, con `printf`/`scanf`, `FILE*`, `__getmainargs`), gli import per ordinale
  (`ws2_32`, `oleaut32`, `dsound`…), le variabili importate e `SDL_RENDER_DRIVER=opengl` per i giochi SDL.
- **Piccole patch al framework** (`Tools/install/fwpatches/`), applicate in un branch locale `recompstudio` e saltate
  se il framework cambia: l'aggancio per le variabili importate, le variabili `SDL_*` passate al gioco, e le `call`
  dirette dentro un'altra funzione trattate come punti d'ingresso. L'aggiornamento non tocca mai il lavoro di Claude
  Code nel framework.

## Esperimenti con giochi open source

`Tests/experiments/` e il workflow *Recomp Studio experiments* scaricano build Windows x64 ufficiali di giochi open
source e le passano al motore dell'app su un Mac Apple Silicon (runner `macos-26`): analisi → progetto → build →
prova di 40 secondi → errori → pacchetto per Claude. Ogni esperimento ha corretto qualcosa nell'app:

| Gioco | Cosa è emerso |
|---|---|
| Woof (Doom) | build in 5 min e avvio fino a `W_Init`; poi una `call` dentro un'altra funzione → patch 0002. SDL statico non è più scambiato per Vulkan |
| vkQuake, Yamagi Quake II | DLL MinGW che usano `msvcrt.dll` → `compat.c`; falso «Unreal Engine» nel report; exe ARM64 riconosciuti |
| GZDoom, SuperTuxKart | DLL del gioco tradotte ma non collegate → corretto il Makefile generato |
| OpenTTD | build in 8 min, si avvia; l'eccezione C++ non gestita ora è spiegata in ERRORI.md |
| OpenMW | installer NSIS aperto in automatico; 24 DLL tradotte; `icudt78.dll` senza codice → incorporata |
| Rigs of Rods (al posto di BeamNG) | installer Inno Setup troppo recente per innoextract → messaggio chiaro |

## Limiti

Recomp Studio automatizza il framework ma non lo sostituisce: un gioco parte solo se il runtime implementa ciò che
usa, e il punteggio di fattibilità è una stima. I giochi Mac 32-bit hanno sempre bisogno degli hook del motore in
`game32.c` (Claude Code può scriverli). I giochi Windows a 32 bit e quelli Direct3D non sono gestiti. Il traduttore
non supporta AVX: i giochi compilati per AVX/AVX2 senza percorso alternativo si fermano su quelle istruzioni. Il runtime
Windows richiede macOS 26.

## Struttura del codice

```
RecompStudio/
  Package.swift, build_app.sh, Resources/      app SwiftUI (macOS 14+), icona, Info.plist
  Sources/RecompStudio/ContentView.swift       finestra e barra laterale
  Sources/RecompStudio/SetupView.swift         Configurazione (Tools.swift: requisiti e installazione)
  Sources/RecompStudio/NewGameSheet.swift      trascina → analisi → report → progetto
  Sources/RecompStudio/ProjectView.swift       pagina del gioco: Compila, Errori, Claude Code, Report
  Sources/RecompStudio/Snapshot.swift          modalità screenshot usata dalla CI
  Sources/RecompStudio/Store.swift             giochi, analisi, creazione della cartella
  Sources/RecompStudio/Runner.swift            comandi in background, barra di progresso
  Tools/rs_analyze.py                          analisi di fattibilità
  Tools/rs.py                                  build, prove, pacchetto per Claude (./rs in ogni gioco)
  Tools/rs_errors.py                           log → errori leggibili
  Tools/rs_project.py, Tools/rs_compat.py      cartella del gioco, Makefile, DLL tradotte, compat.c
  Tools/install/                               installazione degli strumenti e patch al framework
  Tests/experiments/                           esperimenti con giochi open source (CI)
  Tests/fixture/                               gioco di esempio per la prova automatica dell'interfaccia
```
