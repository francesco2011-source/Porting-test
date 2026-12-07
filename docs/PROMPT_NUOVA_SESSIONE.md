# Prompt per una nuova sessione di Claude Code (sul Mac mini M2)

Clona la repo e aprila in Claude Code Desktop:

```
git clone -b claude/epic-fermi-9kztx5 https://github.com/francesco2011-source/Porting-test.git ~/Porting-test
```

Poi incolla questo messaggio:

---

Parla con me in italiano. Questa cartella è **Recomp Studio**, un'app macOS (SwiftUI, Apple Silicon) che fa da
interfaccia a [Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework): prende un gioco Windows
x86-64, lo ricompila in un'app nativa ARM64 e prepara un pacchetto con cui Claude Code sistema bug e ottimizza il gioco.
Repo: https://github.com/francesco2011-source/Porting-test, branch di lavoro `claude/epic-fermi-9kztx5` (`main` ha
ancora solo il README iniziale). Leggi prima `README.md` e `docs/SVILUPPO.md`.

**Struttura:** `app/` (Swift), `engine/` (Python: `rs_analyze.py` analisi, `rs.py` build/prove/pacchetto per Claude,
`rs_errors.py`, `rs_project.py`, `rs_compat.py`), `scripts/` (`build_app.sh`, `make_dmg.sh`, `bundle_python.sh`,
`bundle_framework.sh`, `install/` = gli script che la pagina Configurazione esegue), `tests/` (`fixture/`,
`experiments/`), `.github/workflows/` (`app.yml`: build, prova di installazione senza rete, screenshot, `.dmg`,
Release; `experiments.yml`: giochi open source, avvio manuale).

**Regole che ho deciso:**
- **Recomp-Framework non va mai modificato**: deve restare identico all'originale su GitHub, l'app è solo
  un'interfaccia. Niente patch. Le correzioni di un gioco vanno nella sua cartella `Sorgente/` (`fix.c`,
  `patches.txt`, `native.txt`); le modifiche al framework si possono solo proporre in `Claude/PROPOSTE_FRAMEWORK.md`.
- Tutto si fa dall'app, mai dal Terminale per l'utente finale. Interfaccia semplice, tema scuro, barra di progresso.
- Non mettere altri tool di porting nell'app per ora (valutati: Wine/GPTK, box64/FEX, Ghidra; scartati per ora).
- L'app include Python 3.13 (con capstone e lief) e il framework originale come bundle git; si installa da
  `RecompStudio.dmg` (Release su GitHub, versione attuale nella pagina Releases).
- Fai commit piccoli; non fare push su `main` senza chiedermelo.

**Problema aperto (priorità):** sul mio Mac mini M2 «Installa tutto» nella pagina Configurazione non installava
tutti gli strumenti. Nella versione dopo la 1.0.6 l'installazione non si ferma più al primo errore, gli strumenti
Apple si installano da Aggiornamento Software (con la finestra di Apple come riserva), Homebrew non richiede più Python
e il log completo finisce in `~/RecompStudio/Log/installazione.log` (pulsante «Copia il log per Claude»). Qui siamo
sul Mac vero: controlla con me lo stato (`xcode-select -p`, `/opt/homebrew/bin/brew`, `~/RecompStudio/`), leggi
quel log, trova cosa fallisce e correggi gli script in `scripts/install/` e i controlli in
`app/Sources/RecompStudio/Prerequisites.swift`. Per provare l'app compilata da qui: `scripts/build_app.sh --full`
(poi apri `build/Recomp Studio.app`).

**Dopo:** il piano discusso è una catena che non si ferma mai:
- qualsiasi gioco arriva fino al file per Claude;
- funzioni o DLL non traducibili diventano segnaposto annotati;
- i file che non compilano vengono ritentati con meno ottimizzazioni;
- prima build veloce, avanzamento visibile, ripresa dopo un'interruzione;
- giochi non traducibili (32 bit, .NET/Unity) ricevono comunque report e istruzioni;
- un unico `Claude/ISTRUZIONI.md` con stato, priorità, ricette e profilo delle prestazioni.

Tutto questo senza modificare il framework. Ne parliamo prima di cominciare.

**Esperimenti fatti** (CI, `tests/experiments/`):
- Woof, OpenTTD, GZDoom e OpenMW compilano in ARM64 ma non arrivano ancora a disegnare.
- SuperTuxKart supera i 200 minuti di build.
- vkQuake si ferma nella traduzione.
- Yamagi Quake II è a 32 bit.
- L'installer di Rigs of Rods non si apre.

Dettagli in `docs/SVILUPPO.md`.
