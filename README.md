# Lustro

App macOS personale per pulire il Mac con criterio. Specifiche: [docs/SPEC.md](docs/SPEC.md).

Stato: **M1 – solo analisi**. Nessuna azione su file.

```
swift run Lustro            # l'app (Panoramica e dettaglio categorie)
swift run lustro-report     # la stessa analisi in Terminale, nel formato di tools/mac-report.sh
swift test
```

Verifica di M1: `diff <(bash tools/mac-report.sh) <(swift run lustro-report)` deve differire solo per
intestazione, riga del disco, sezione 3 (Xcode, lasciato a SimCleaner) e il riepilogo per categoria aggiunto in fondo.
I due comandi vanno lanciati dallo stesso Terminale, così hanno gli stessi permessi (Accesso completo al disco).
