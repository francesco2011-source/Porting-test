# Recomp Studio

Un'app per Mac Apple Silicon che usa [Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework)
senza Terminale. Prende la tua copia di un gioco, la ricompila in un'app nativa con una barra di progresso, mette tutto
in una cartella ordinata e prepara un pacchetto con cui Claude Code (app desktop) può sistemare bug e ottimizzare il
gioco. L'impostazione si ispira al Builder di [Liberty Pro Max](https://github.com/Awis13/liberty-pro-max).

## Installazione

Scarica l'artifact `RecompStudio` dall'ultima esecuzione di *Recomp Studio (macOS app)* nella scheda **Actions** della
repo, estrai lo zip e sposta *Recomp Studio.app* in Applicazioni. L'app non è firmata da Apple: la prima volta apri
Impostazioni di Sistema › Privacy e sicurezza › **Apri comunque**.

Per compilarla tu (servono gli strumenti per sviluppatori di Apple): `cd RecompStudio && ./build_app.sh --install`.

## Come si usa

Una sola finestra, cinque passaggi:

1. **Il tuo gioco** — trascina la cartella del gioco, il suo `.exe` o l'app Mac. Recomp Studio trova l'eseguibile
   giusto e lo analizza: formato, motore, grafica (Vulkan e OpenGL sì, Direct3D no), DRM e protezioni, anti-cheat,
   DLL del gioco, e quante funzioni Windows usate dal gioco esistono già nel runtime. Ne esce un **report di
   fattibilità** con verdetto e punteggio.
2. **Strumenti** — controlla cosa serve e lo installa con un clic (strumenti di Apple, Homebrew, Python, framework,
   strumenti e SDK Vulkan). Quando serve, macOS chiede la password con la sua finestra.
3. **Ricompilazione** — un pulsante, una barra di progresso con passaggio, percentuale e tempo rimanente: driver
   Vulkan (solo la prima volta), traduzione del codice, compilazione ARM64, creazione dell'app.
4. **Risultato** — *Gioca*, *Mostra nel Finder* e **Prova e raccogli i bug**: il gioco gira 45 secondi e
   Recomp Studio registra crash, funzioni mancanti ed errori, spiegati in italiano, confrontandoli con la prova
   precedente.
5. **Pacchetto per Claude Code** — apri la cartella del gioco in Claude Code e scrivi «Leggi Claude/ATTIVITA.md e
   inizia.» Claude corregge, ricompila e prova da solo (`./rs test`).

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
  Sources/RecompStudio/MainView.swift          la finestra: i cinque riquadri
  Sources/RecompStudio/ToolsCard.swift         requisiti e installazione
  Sources/RecompStudio/Store.swift             giochi, analisi, creazione della cartella
  Sources/RecompStudio/Runner.swift            comandi in background, barra di progresso
  Tools/rs_analyze.py                          analisi di fattibilità
  Tools/rs.py                                  build, prove, pacchetto per Claude (./rs in ogni gioco)
  Tools/rs_errors.py                           log → errori leggibili
  Tests/fixture/                               gioco di esempio per la prova automatica dell'interfaccia
```
