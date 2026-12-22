# Rilasciare una nuova versione di Lustro

Le versioni escono come **Release** di questo repository. Lustro controlla all'avvio e ogni 4 ore se ce n'è una nuova (Sparkle), mostra le novità e chiede se installarla. Se è in background manda una notifica. Non si riavvia mai a metà di una pulizia.

## Rilascio (ogni volta)

1. Alza la versione nel file `VERSION` (es. `0.2.0` → `0.3.0`) e scrivi le novità in `CHANGELOG.md`, in una sezione `## 0.3.0`.
2. Commit e push su `main`.
3. GitHub Actions (workflow *Release*) vede che la `0.3.0` non ha ancora una Release: costruisce, firma, notarizza e pubblica `v0.3.0`, con il `.dmg` per la prima installazione e lo `.zip` per gli aggiornamenti.

I push che non cambiano `VERSION` non pubblicano nulla. Se un rilascio fallisce, si riprova al push successivo o a mano da Actions › Release › **Run workflow**.

## Configurazione iniziale (una volta sola, sul Mac)

1. **Esporta il certificato.** Accesso Portachiavi › *I miei certificati*, tasto destro su «Developer ID Application: …» › **Esporta**, formato `.p12`, con una password a tua scelta.
2. **Crea una password specifica per le app** su [account.apple.com](https://account.apple.com) › Accesso e sicurezza.
3. **Lancia** `tools/setup-release.sh ~/Desktop/Certificato.p12`. Controlla tutto, crea la chiave degli aggiornamenti e salva i segreti su GitHub.
4. Cancella il `.p12`.

**Non perdere la chiave degli aggiornamenti.** È nel Portachiavi («Private key for signing Sparkle updates», account `lustro`). Se si perde, le app già installate rifiutano le versioni nuove e vanno riscaricate a mano. Per una copia da tenere in un posto sicuro:

```bash
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account lustro -x lustro-sparkle-key.txt
```

## Compilare in locale

`tools/build-app.sh --install` installa una copia di sviluppo, che **non** si aggiorna da sola. Per tornare alla versione definitiva si riscarica il `.dmg` dall'ultima Release: impostazioni, registro e Accesso completo al disco restano, perché la firma è la stessa.
