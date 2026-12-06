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

## Cosa fa

| Sezione | |
|---|---|
| **Configurazione** | Controlla e installa i requisiti: Command Line Tools, Homebrew, Python 3.13, ambiente Python con `capstone==5.0.6` e `lief==0.16.6`, Recomp-Framework (clonato in `~/RecompStudio`), strumenti per il driver Vulkan, Vulkan SDK, Rosetta, OpenSSL. Pulsante «Installa tutto». |
| **Nuovo gioco** | Trascini l'`.exe` (Windows x86-64) o l'app Mac Intel 32-bit. Riconosce il formato, trova cartella Steam e App ID, estrae la parte i386 dai binari universali, calcola l'intervallo `__text`, e genera `Makefile`, `game.c`/`game32.c` e i file di supporto. |
| **Compila** | I passaggi del framework come schede: driver Vulkan (`make kosmickrisp`, riutilizzabile tra progetti), traduzione (`make gen`), compilazione e app (`make app`), verifica istruzioni (`make fuzz`). «Esegui tutto», console in tempo reale, interruzione. |
| **Impostazioni** | Tutti i campi di `RtGame` / `Rt32Game` come modulo. Salvando si riscrive solo il blocco gestito di `game.c`: il codice scritto a mano resta. |
| **Avvio** | Avvia il gioco con l'output in console e le opzioni di diagnostica del runtime (`RT_FPS`, `RT_STRICT`, `RT_WATCHDOG`, `RT32_HUD`, …). |
| **Diagnostica** | Elenca le funzioni Windows (o i metodi Cocoa) non implementate, lette dalla console e dal log in `~/Library/Logs`. |
| **Simboli** (Mac 32-bit) | Elenco filtrabile delle funzioni dell'eseguibile, per trovare i punti d'ingresso del motore da usare negli hook. |
| **Steam (NSR)** | Installa NightSight Recomp e collega un'app al suo gioco in Steam (serve NotProton). |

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
  Sources/RecompStudio/
    Runner.swift             esecuzione dei comandi con output in streaming
    Prerequisites.swift      controlli e installazioni
    BinaryInspector.swift    riconoscimento PE / Mach-O, __text, Steam
    Project.swift            modello del progetto e generazione di Makefile / game.c
    Store.swift              creazione e salvataggio dei progetti
    *View.swift              interfaccia
```
