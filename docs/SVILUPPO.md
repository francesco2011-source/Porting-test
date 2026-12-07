# Recomp Studio: dettagli tecnici

## Come è fatta

- **app/**: SwiftUI, macOS 14+. `ContentView` (finestra e barra laterale), `SetupView` e `Prerequisites`
  (Configurazione), `NewGameSheet` (trascina → analisi → report → progetto), `ProjectView` (Compila, Errori, Claude
  Code, Report), `Runner` (comandi in background e barra di progresso), `Engine` (dove sono motore, Python e framework
  inclusi), `Snapshot` (modalità screenshot usata dalla CI).
- **engine/**: `rs_analyze.py` (fattibilità), `rs.py` (build, prove, pacchetto per Claude: `./rs` in ogni gioco),
  `rs_errors.py` (log → errori leggibili), `rs_project.py` e `rs_compat.py` (cartella del gioco, Makefile, DLL
  tradotte, `compat.c`).
- **Dentro l'app** (`Contents/Resources`): `tools/` (motore e `install/`), `python/` (Python 3.13 di
  python-build-standalone con capstone e lief), `Recomp-Framework.bundle` (il framework originale, come bundle git).
  Alla prima configurazione Python viene copiato in `~/RecompStudio/python` e il framework clonato in
  `~/RecompStudio/Recomp-Framework`: percorsi fissi, che usano anche i progetti e Claude Code.

## Il framework resta l'originale

Recomp Studio non modifica Recomp-Framework: lo installa e lo aggiorna esattamente com'è su GitHub (la Configurazione
avvisa se trova modifiche locali, e le versioni precedenti che applicavano patch vengono riportate all'originale).
Tutto ciò che serve a un gioco sta nella sua cartella `Sorgente/`:

- **DLL del gioco** tradotte insieme all'exe (`MODULE_RULES` del framework), con indirizzi calcolati da sé.
- **`compat.c`**, generato a ogni build dagli import del gioco: il C runtime `msvcrt.dll` dei giochi compilati con
  MinGW (inoltrato all'UCRT del runtime, con `printf`/`scanf`, `FILE*`, `__getmainargs`) e gli import per ordinale
  (`ws2_32`, `oleaut32`, `dsound`…). Le variabili importate e le DLL di soli dati (il framework non ha un aggancio per
  loro) sono elencate in fondo come mancanti, con la ricetta per Claude.
- **`fix.c`**, di Claude Code: le funzioni Windows che il runtime non ha. Recomp Studio non lo riscrive mai, e una
  funzione definita lì prende il posto di quella di `compat.c`.
- **`patches.txt` e `native.txt`** (del framework) per aggirare nel gioco un limite del traduttore.
- Quando solo una modifica al framework può risolvere, Claude la descrive in `Claude/PROPOSTE_FRAMEWORK.md` e chiede.

## Esperimenti con giochi open source

`tests/experiments/` e il workflow *Recomp Studio experiments* scaricano build Windows x64 ufficiali di giochi open
source e le passano al motore dell'app su un Mac Apple Silicon (runner `macos-26`): analisi → progetto → build →
prova di 40 secondi → errori → pacchetto per Claude. Ogni esperimento ha corretto qualcosa nell'app:

| Gioco | Cosa è emerso |
|---|---|
| Woof (Doom) | build in 5 min e avvio fino a `W_Init`; poi una `call` dentro un'altra funzione non tradotta. SDL statico non è più scambiato per Vulkan |
| vkQuake, Yamagi Quake II | DLL MinGW che usano `msvcrt.dll` → `compat.c`; falso «Unreal Engine» nel report; exe ARM64 riconosciuti |
| GZDoom | DLL del gioco tradotte ma non collegate → corretto il Makefile generato; build in 10 min, crash all'avvio → crash report automatico |
| SuperTuxKart | 21 DLL tradotte; la build supera il limite di 200 min del test → la build interrotta ora è segnalata come tale |
| OpenTTD | build in 8 min, si avvia; l'eccezione C++ non gestita ora è spiegata in ERRORI.md |
| OpenMW | installer NSIS aperto in automatico; 24 DLL tradotte; `icudt78.dll` senza codice → segnalata; build in 32 min, non disegna → campionamento automatico del processo |
| Rigs of Rods (al posto di BeamNG) | installer Inno Setup troppo recente per innoextract → messaggio chiaro |

## Limiti

Recomp Studio automatizza il framework ma non lo sostituisce: un gioco parte solo se il runtime implementa ciò che
usa, e il punteggio di fattibilità è una stima. I giochi Mac 32-bit hanno sempre bisogno degli hook del motore in
`game32.c` (Claude Code può scriverli). I giochi Windows a 32 bit e quelli Direct3D non sono gestiti. Il traduttore
non supporta AVX: i giochi compilati per AVX/AVX2 senza percorso alternativo si fermano su quelle istruzioni. Il runtime
Windows richiede macOS 26.

