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
  python-build-standalone con capstone e lief), `Recomp-Framework.bundle` (il framework con le patch, come bundle git).
  Alla prima configurazione Python viene copiato in `~/RecompStudio/python` e il framework clonato in
  `~/RecompStudio/Recomp-Framework`: percorsi fissi, che usano anche i progetti e Claude Code.

## Cosa aggiunge al framework

- **DLL del gioco** tradotte insieme all'exe (`MODULE_RULES`), con indirizzi calcolati da sé; le DLL di soli dati
  (es. `icudt78.dll` di ICU) vengono incorporate nell'app invece che tradotte.
- **`Sorgente/compat.c`**, generato a ogni build dagli import del gioco: il C runtime `msvcrt.dll` dei giochi compilati
  con MinGW (inoltrato all'UCRT del runtime, con `printf`/`scanf`, `FILE*`, `__getmainargs`), gli import per ordinale
  (`ws2_32`, `oleaut32`, `dsound`…), le variabili importate e `SDL_RENDER_DRIVER=opengl` per i giochi SDL.
- **Piccole patch al framework** (`scripts/install/fwpatches/`), applicate in un branch locale `recompstudio` e saltate
  se il framework cambia: l'aggancio per le variabili importate, le variabili `SDL_*` passate al gioco, e le `call`
  dirette dentro un'altra funzione trattate come punti d'ingresso, le DLL senza `.pdata`, e il nome e il messaggio
  delle eccezioni C++ nel log. L'aggiornamento non tocca mai il lavoro di Claude
  Code nel framework.

## Esperimenti con giochi open source

`tests/experiments/` e il workflow *Recomp Studio experiments* scaricano build Windows x64 ufficiali di giochi open
source e le passano al motore dell'app su un Mac Apple Silicon (runner `macos-26`): analisi → progetto → build →
prova di 40 secondi → errori → pacchetto per Claude. Ogni esperimento ha corretto qualcosa nell'app:

| Gioco | Cosa è emerso |
|---|---|
| Woof (Doom) | build in 5 min e avvio fino a `W_Init`; poi una `call` dentro un'altra funzione → patch 0002. SDL statico non è più scambiato per Vulkan |
| vkQuake, Yamagi Quake II | DLL MinGW che usano `msvcrt.dll` → `compat.c`; falso «Unreal Engine» nel report; exe ARM64 riconosciuti |
| GZDoom | DLL del gioco tradotte ma non collegate → corretto il Makefile generato; build in 10 min, crash all'avvio → crash report automatico |
| SuperTuxKart | 21 DLL tradotte; la build supera il limite di 200 min del test → la build interrotta ora è segnalata come tale |
| OpenTTD | build in 8 min, si avvia; l'eccezione C++ non gestita ora è spiegata in ERRORI.md |
| OpenMW | installer NSIS aperto in automatico; 24 DLL tradotte; `icudt78.dll` senza codice → incorporata; build in 32 min, non disegna → campionamento automatico del processo |
| Rigs of Rods (al posto di BeamNG) | installer Inno Setup troppo recente per innoextract → messaggio chiaro |

## Limiti

Recomp Studio automatizza il framework ma non lo sostituisce: un gioco parte solo se il runtime implementa ciò che
usa, e il punteggio di fattibilità è una stima. I giochi Mac 32-bit hanno sempre bisogno degli hook del motore in
`game32.c` (Claude Code può scriverli). I giochi Windows a 32 bit e quelli Direct3D non sono gestiti. Il traduttore
non supporta AVX: i giochi compilati per AVX/AVX2 senza percorso alternativo si fermano su quelle istruzioni. Il runtime
Windows richiede macOS 26.

