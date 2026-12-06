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
2. **Aggiungi gioco** (+) — trascina la cartella del gioco, il suo `.exe` o l'app Mac. Recomp Studio trova
   l'eseguibile e mostra il **report di fattibilità**: verdetto, punteggio, grafica, protezioni, funzioni Windows già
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

## Limiti

Recomp Studio automatizza il framework ma non lo sostituisce: un gioco parte solo se il runtime implementa ciò che
usa, e il punteggio di fattibilità è una stima. I giochi Mac 32-bit hanno sempre bisogno degli hook del motore in
`game32.c` (Claude Code può scriverli). I giochi Windows a 32 bit e quelli Direct3D non sono gestiti. Il runtime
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
  Tests/fixture/                               gioco di esempio per la prova automatica dell'interfaccia
```
