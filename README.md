# Lustro

App macOS personale per pulire il Mac con criterio. Specifiche: [docs/SPEC.md](docs/SPEC.md).

Stato: **M5** – analisi, pulizia guidata, azioni reali (residui e file tuoi solo con backup recente), barra dei menu, controllo settimanale e notifiche. La modalità prova è attiva di default.

```
tools/build-app.sh --install   # crea Lustro.app firmata (Developer ID) e la installa in /Applications
swift run Lustro            # l'app avviata da Terminale, per lo sviluppo
swift run lustro-report     # la stessa analisi in Terminale, nel formato di tools/mac-report.sh
swift run lustro-report --prova dormantProjects   # i controlli prima di agire, senza toccare nulla
swift test
```

Verifica di M1: `diff <(bash tools/mac-report.sh) <(swift run lustro-report)` deve differire solo per
intestazione, riga del disco, sezione 3 (Xcode, lasciato a SimCleaner) e il riepilogo per categoria aggiunto in fondo.
I due comandi vanno lanciati dallo stesso Terminale, così hanno gli stessi permessi (Accesso completo al disco).

Al primo avvio di `/Applications/Lustro.app` concedi l'Accesso completo al disco (Impostazioni di Sistema →
Privacy e sicurezza → Accesso completo al disco). La firma è sempre la stessa, quindi il permesso resta anche
dopo le reinstallazioni. L'icona si rigenera con `swift tools/make-icon.swift Packaging`.
