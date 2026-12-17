# Factory Release Kit v1 — Battery Guard

Stato: ADOTTATO COME INVENTARIO / NON STORE READY. Contratto centrale: https://github.com/riccardopinato/App-Factory-Core/tree/b2ccbf651e27dcd27055e1bde00853df1e972a10/release-kit/v1

Questo modulo descrive lo stato della pubblicazione, non installa SDK, non modifica permessi, firme, backend o flussi dati. Le dichiarazioni del manifest devono essere riesaminate per l'esatto AAB produttivo, il merged manifest, le dipendenze/SDK e i comportamenti osservati.

## Risorse riutilizzate

- privacy_in_app: disponibile un riepilogo tecnico; informativa ufficiale da collegare (null)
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

## Play | quarta app | decisione QA, non pubblicazione

La scheda [localizzata](../PLAY_STORE_LISTING.md) comprende titolo, breve,
estesa e note per sei lingue. Non è un'offerta attivata. Il riepilogo offline in
[Impostazioni](PHASE2_IN_APP.md) e le scelte UMP non sostituiscono la policy
ufficiale. I gate del manifest restano invariati.

### Materiale pronto per la valutazione

- [Icona](assets/play-icon.png), 512×512 RGBA e [grafica](assets/play-feature.png),
  1024×500 RGB, riprendono i tre tracciati del vettore Android
  `ic_launcher_monochrome.xml`, fondo `#031E1F` del launcher. Marchio testuale
  in Inter Bold; nessuna schermata simulata e nessun cambio al launcher.
  Restano da approvare la resa e i diritti per la scheda.
- Categoria proposta Strumenti; app gratuita con annunci, acquisto singolo
  `battery_guard_pro_lifetime`, nessun account app. Dichiarare annunci e
  verificare l'ID pubblicitario sul manifest **del bundle finale**. Accesso base
  senza credenziali, percorso Pro da documentare al revisore nella Console.
  Il proprietario conferma pubblico e risposte IARC, prezzo e contatti.
- [Bozza FGS e sequenza video](../PLAY_FGS_SPECIAL_USE_DRAFT.md);
  [flussi dati e permessi](../DATA_SAFETY.md); [bozza privacy](../PRIVACY_POLICY.md).
  Non inviare prima di verifica degli SDK, policy pubblica e contatto effettivo.

### Candidato riproducibile, non distribuibile

La CI esistente fa checkout dell'head della PR, non del merge sintetico.
Solo per la PR QA di questo repository, dopo la stima DEX, conserva per 5 giorni
`BatteryGuard-QA-debug-<head>-<attempt>`: APK debug ARM64 e rapporto DEX del
medesimo file. Incrociare `source_sha` con head PR, `workflow_sha` con SHA evento
e SHA-256 APK con `artifact_sha256`. Uno ZIP senza questa corrispondenza è da
scartare. ID pubblicitari di test e nessun flag Pro forzato. La chiave debug
è effimera: non adatto ad aggiornare dati reali, ad accesso Play, a prove
N → N+1 o alla distribuzione. Non sostituisce le due build INTERNAL né l'AAB.
Firma persistente e deploy Web restano su dispatch esplicito, non autorizzato qui.

### Un'unica sessione per raccogliere le prove mancanti

1. Prima di prove su dispositivo: autorizzare il candidato con firma/versione
   compatibili e identificare package, versione, SHA e modello/OS. Nessuna
   installazione, acquisto o aggiornamento implicito. Servono Samsung e Xiaomi
   come previsto nella [matrice](../PHYSICAL_ACCEPTANCE_MATRIX.md).
2. Con soli dati di prova, acquisire la Home durante una vera ricarica e lo
   storico dopo una sessione. Terza schermata facoltativa: un profilo Free in
   Charge Doctor. Usare schermate Android autentiche nella lingua di destinazione,
   senza dati privati né simulazioni Web. Per smartphone: almeno due immagini,
   ad esempio 1080×1920, PNG RGB, nessun bordo o attestato sovrapposto.
3. Nella stessa sessione registrare avvio esplicito → notifica persistente →
   schermo spento e avviso reale → arresto. Verificare anche permesso negato,
   canale disattivato, risparmio energetico, riavvio e conservazione dati secondo
   la matrice. Eventuali comandi OEM vanno distinti dagli avvisi. Non bastano
   per chiudere Billing, privacy, affidabilità notturna o Play.
4. Sul canale autorizzato in seguito verificare ripristino acquisto, rimborso,
   revoca, stato pending, zero richieste annunci per Pro e consenso UMP.
   La verifica server affidabile non è implementata: resta bloccante, non
   attivare servizi né aggirare il controllo.

Riferimenti: [risorse grafiche](https://support.google.com/googleplay/android-developer/answer/9866151)
e [servizio in primo piano](https://support.google.com/googleplay/android-developer/answer/13392821).
