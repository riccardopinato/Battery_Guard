# Factory Release Kit v1 — Battery Guard

Stato: ADOTTATO COME INVENTARIO / NON STORE READY. Contratto centrale: https://github.com/riccardopinato/App-Factory-Core/tree/b2ccbf651e27dcd27055e1bde00853df1e972a10/release-kit/v1

Questo modulo descrive lo stato della pubblicazione, non installa SDK, non modifica permessi, firme, backend o flussi dati. Le dichiarazioni del manifest devono essere riesaminate per l'esatto AAB produttivo, il merged manifest, le dipendenze/SDK e i comportamenti osservati.

## Risorse riutilizzate

- privacy_in_app: NON DISPONIBILE / da collegare (null)
- data_inventory: `DATA_SAFETY.md`
- release_checklist: `RELEASE_GATE.md`
- store_listing: `PLAY_STORE_LISTING.md`
- Privacy policy esterna HTTPS: NON VERIFICATA (null)
- Canale supporto esterno verificato: NON VERIFICATO (null)

## Rischi e attività specifiche

- PRIVACY_POLICY.md e DATA_SAFETY.md sono bozze; URL pubblico e canale di supporto non ancora verificati.
- Google Play Billing lifetime richiede verifica acquisti lato trusted backend e prove su Play Internal Testing.
- AdMob/UMP, dichiarazione FGS specialUse e test fisici Samsung/Xiaomi restano richiesti.
- Non confondere il tile UMP per le scelte pubblicitarie con un accesso in-app all'intera informativa privacy.

## Controllo CI

Il workflow `.github/workflows/build-apk.yml` esegue il validatore centrale fissato al commit `b2ccbf651e27dcd27055e1bde00853df1e972a10`.
La modalità standard valida la struttura **senza dichiarare la release pronta**; il comando
`--require-ready` deve fallire finché resta un gate applicabile NOT_VERIFIED/BLOCKED/FAIL.
CI Android/Flutter, AppLab, QA fisica e Google Play mantengono autorità separate.

Baseline del repository prima dell'adozione: `1343f09d21ace8adf3976b3fd347183f38e5ab68`. Non usare tale SHA come prova di runtime o release.

## Operatore Google Play — FGS (09/12/2026)

[Bozza dichiarazione e piano video specialUse](../PLAY_FGS_SPECIAL_USE_DRAFT.md). Il contenuto prepara l'adempimento, non dimostra l'idoneità Play, il comportamento fisico né la firma di produzione.
