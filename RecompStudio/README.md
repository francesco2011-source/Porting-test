# Recomp Studio

App macOS nativa (SwiftUI, Apple Silicon) per usare [Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework)
senza riga di comando: prepara il Mac, crea i progetti, traduce e compila i giochi, li avvia e mostra cosa manca.

## Installazione

**Da GitHub Actions (senza compilare):** apri la scheda *Actions* della repo, scegli l'ultima esecuzione di
"Recomp Studio (macOS app)" e scarica l'artifact `RecompStudio`. Estrai lo zip e sposta *Recomp Studio.app* in
Applicazioni. La prima volta: tasto destro › *Apri* (l'app è firmata ad hoc, non notarizzata). Se macOS la blocca
comunque: `xattr -dr com.apple.quarantine "/Applications/Recomp Studio.app"`.

**Compilandola tu** (servono gli Xcode Command Line Tools):

```sh
cd RecompStudio
./build_app.sh --install
```

## Il flusso

```
Trascina .exe / app / cartella del gioco
        ↓
Analisi automatica            (rs_analyze.py)
        ↓
Report di fattibilità         verdetto Facile / Media / Difficile / Molto difficile / Non fattibile, punteggio 0–100
        ↓
Generazione progetto          Makefile, game.c, ./rs, repository git
        ↓
Build ARM64                   ./rs build  (traduzione + compilazione + .app)
        ↓
Log errori leggibili          scheda Errori, .recomp/ERRORS.md
        ↓
Pacchetto per Claude Code     CLAUDE.md, .recomp/TASK.md, .claude/settings.json
        ↓
Fix, rebuild, test            ./rs test: storico, problemi risolti/nuovi, modifiche git
```

**Analisi.** Trova da solo l'eseguibile giusto in una cartella e controlla: formato (Windows x86-64 o Mac Intel
32-bit), motore (Unity, Unreal, …), API grafica (Vulkan e OpenGL supportate; Direct3D no), DRM e protezioni (SteamStub,
packer, codice cifrato), anti-cheat, .NET/Mono, DLL del gioco da tradurre, dimensione. Confronta ogni funzione importata
con quelle che il runtime del framework implementa davvero (letto dal sorgente) e calcola la copertura. Con «Analisi
approfondita» disassembla il codice cercando istruzioni non supportate (AVX, SSE4.2 stringa).

**Errori leggibili.** Il log di build e quello del gioco diventano un elenco ordinato per gravità, ciascuno con una
spiegazione in italiano e il punto da correggere: errori di compilazione (con il codice attorno), simboli mancanti,
traduttore fermato, istruzioni non supportate, funzioni Windows mancanti, DLL e componenti COM mancanti, crash (con
segnale, funzione e stack), codice non tradotto, shader.

**Claude Code.** `./rs handoff` scrive `CLAUDE.md` (percorsi, comandi, dove vanno le correzioni nel runtime, nel
traduttore o nel progetto, regole), l'obiettivo della sessione e i permessi (`./rs` e `make` consentiti, `make clean` e i
file del gioco vietati). L'app avvia `claude` nel Terminale sulla cartella del progetto con accesso al framework. Claude
lavora a cicli: correggi → `./rs test` → confronta con `./rs history`, e annota tutto in `.recomp/NOTES.md`.

**Fix & test.** Ricompila e testa con un clic (durata e opzioni di diagnostica a scelta), storico con esito, frame
catturato, problemi risolti e nuovi, file modificati nel progetto e nel framework, diff e checkpoint git.

### `./rs` (in ogni progetto, usato da app e Claude Code)

| Comando | |
|---|---|
| `./rs analyze [--deep]` | report di fattibilità → `.recomp/REPORT.md` |
| `./rs build [--clean]` | traduce se serve, compila, crea l'app → `.recomp/build.log`, errori leggibili |
| `./rs run [--seconds N] [VAR=val…]` | avvia il gioco per N secondi, raccoglie log, frame ed errori → `.recomp/runs/<ora>/` |
| `./rs test` | build + run |
| `./rs errors` | errori leggibili dell'ultima build e dell'ultimo test |
| `./rs history` | tutti i test, con problemi risolti/nuovi |
| `./rs handoff` | pacchetto per Claude Code |

### Altre sezioni

| Sezione | |
|---|---|
| **Configurazione** | Controlla e installa i requisiti: Command Line Tools, Homebrew, Python 3.13 con `capstone` e `lief`, Recomp-Framework, strumenti e SDK Vulkan, Rosetta, Claude Code, OpenSSL. |
| **Impostazioni** | Tutti i campi di `RtGame` / `Rt32Game`. Salvando si riscrive solo il blocco gestito di `game.c`. |
| **Simboli** (Mac 32-bit) | Funzioni dell'eseguibile, per trovare i punti d'ingresso del motore. |
| **Steam (NSR)** | Collega l'app al suo gioco in Steam (serve NotProton). |

## Limiti

Recomp Studio automatizza il framework, ma non lo sostituisce: un gioco parte solo se il runtime implementa ciò che
usa. Per i giochi Windows x86-64 spesso basta compilare e provare; se mancano funzioni, la scheda Diagnostica le
elenca. I giochi Mac 32-bit richiedono sempre di scrivere a mano gli hook in `game32.c`. I giochi Windows a 32 bit
(target `win32`, sperimentale) non sono gestiti dall'app. Il runtime Windows richiede macOS 26.

## Struttura

```
RecompStudio/
  Package.swift              pacchetto Swift (macOS 14+)
  build_app.sh               crea "Recomp Studio.app" (icona, Info.plist, firma ad hoc)
  Resources/                 Info.plist, generatore dell'icona
  Tools/rs_analyze.py        analisi di fattibilità (solo libreria standard; capstone facoltativo)
  Tools/rs.py                build, test, errori leggibili, storico, pacchetto per Claude Code
  Sources/RecompStudio/
    Engine.swift             collegamento con il motore Python e modelli dei suoi JSON
    Runner.swift             esecuzione dei comandi con output in streaming
    Prerequisites.swift      controlli e installazioni
    BinaryInspector.swift    riconoscimento PE / Mach-O, __text, Steam
    Project.swift            modello del progetto e generazione di Makefile / game.c
    Store.swift              creazione e salvataggio dei progetti
    *View.swift              interfaccia
```
