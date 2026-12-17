# Piano: IR di medio livello e front-end modulare, senza fork

Data: 15 dicembre 2026
Base: Blaise `4b1f5ce3` (master allineato a origin il 15 dicembre 2026)
Riferimento: `VALUTAZIONE-BLAISE.md` (nel clone locale di Blaise, non in questo repository), debolezze 1, 2 e 5; fasi 2 e 3 della roadmap.

Stato delle affermazioni: ciò che è marcato **verificato** è stato letto nel codice a questo commit. I punti marcati **da provare** sono stati chiusi dallo spike della tappa 0: l'esito è nella sezione 9 e prevale sul testo delle sezioni precedenti.

## 1. Il vincolo e la scelta di fondo

Il vincolo è non avere un fork e non riapplicare patch dopo ogni pull. Ne segue una regola sola: **nessun file di upstream viene modificato**. Tutto il lavoro vive in un repository separato che usa i sorgenti del compilatore come libreria.

Questo è già un uso previsto dall'autore (verificato):

- `tools/blaise-guard/project.xml` mette `../../compiler/src/main/pascal` nel percorso delle unit e usa `uLexer`, `uParser`, `uAST` «so it always analyses the grammar the compiler currently accepts (no vendored, drifting copy)».
- `tools/bif-coverage` e `tools/flag-coverage` fanno lo stesso.
- `CONTRIBUTING.adoc` (11 dicembre) dice che le librerie che si appoggiano a Blaise vanno sviluppate in repository separati.

Conseguenza: un pull non può più dare conflitti. Il rischio cambia natura: quando upstream modifica `uAST` o `uSymbolTable`, il nostro codice può non compilare o dare risultati diversi. Questo si gestisce con un pin e una prova automatica (sezione 6), non con merge manuali.

### Alternative scartate

| Alternativa | Perché no |
|---|---|
| Fork con rebase periodico | 78 commit in tre giorni, concentrati in `uSemantic.pas` e nei due backend: conflitti continui |
| Serie di patch (quilt, `git am`) | Stesso problema, spostato da git a mano |
| Unit con lo stesso nome messe prima nel percorso (shadowing) | È una copia del file di upstream: invecchia a ogni commit |
| Proporre subito l'IR all'autore | `CONTRIBUTING` accetta oggi solo discussioni e piccole correzioni; un IR è «large (multi-month)» anche per lui (`docs/future-improvements.adoc`, «A real MIR») |

## 2. Cosa offre upstream come punti di aggancio

Verificato a `4b1f5ce3`:

- **L'AST esce dalla semantica già annotato.** I nodi portano `ResolvedType`, `ResolvedMethod`, `ResolvedDecl`, `ResolvedEmitName`, `ResolvedProcType` e simili (oltre 40 campi in `uAST.pas`). È il contratto che i backend di upstream consumano, quindi è anche l'ingresso naturale dell'IR.
- **API pubblica della semantica**: `TSemanticAnalyser.Analyse`, `AnalyseUnitForExport`, `AnalyseUnitInterface`/`AnalyseUnitImplementation`, `GetSymbolTable`.
- **Caricamento delle unit**: `TUnitLoader.LoadAll` restituisce le unit in ordine di dipendenza.
- **Assembler interno richiamabile**: `AssembleToObject(AAsmText, AOutputPath)` e `AssembleToBytes` in `blaise.assembler.x86_64`.
- **Link riusabile**: `GetDriver(bkNative).LinkProgram(AIRFile, AOutputFile, AOpts, AExtraObjects)`.
- **Decisioni ARC e ABI già fuori dai backend**: `blaise.codegen.pas` (`ArcExprOwnsRef`, `ArcScopeExitReleaseKind`, `RecretClassify`, `CodegenMangle`) e `blaise.codegen.arcshapes.pas` (`TConstArgMode`, `CollectAddressTaken`). L'IR le riusa invece di riscriverle.
- **Registro dei target aperto**: `TTargetRegistry.Register` è indicizzato per nome e l'ultima registrazione vince; `TTargetToolkit.MakeBackend` è virtuale.

Ostacoli, sempre verificati:

- **Il driver non è una libreria.** La sequenza carica-analizza-genera-collega sta in `Blaise.pas` (2.079 righe, file `program`). Serve un driver nostro, più piccolo.
- **`TBackendKind = (bkNative)` è un enum chiuso**: non si può registrare un secondo driver senza toccare upstream. L'aggancio passa quindi dal registro dei target o dal nostro driver, non da `--backend`.
- **Niente `{$I}`** (ADR-0115): una classe non si può spezzare in file inclusi.
- **I nodi dell'AST non hanno `Accept`**: `blaise-guard` si è scritto il proprio walker (`guard.ast.walker.pas`).

## 3. Architettura proposta

Repository nuovo, nome di lavoro `blaise-mir`, accanto al clone (`~/IdeaProjects/blaise-mir`), con upstream come submodule fissato a un commit.

```
blaise-mir/
  upstream/                  submodule graemeg/blaise, fissato da upstream.pin
  project.xml                unitPaths: src/main/pascal, upstream/compiler/src/main/pascal,
                             upstream/stdlib/src/main/pascal
  src/main/pascal/
    BlaiseMir.pas            driver: opzioni, caricamento, semantica, IR, emissione, link
    mir.types.pas            tipi dell'IR
    mir.instr.pas            istruzioni, blocchi, funzioni, modulo
    mir.build.pas            costruttore (API usata dall'abbassamento)
    mir.print.pas            formato testuale (--emit-mir) e lettore per i test
    mir.verify.pas           verificatore di buona formazione
    mir.visit.pas            dispatch per classe di nodo AST (tabella, niente catene di is)
    mir.lower.decl.pas       routine, parametri, locali, frame
    mir.lower.stmt.pas       istruzioni e flusso di controllo
    mir.lower.expr.pas       espressioni
    mir.lower.call.pas       chiamate, convenzioni, ritorno di aggregati
    mir.lower.arc.pas        retain/release, pulizia a fine scope
    mir.lower.exc.pas        try/except/finally
    mir.opt.*.pas            passi di ottimizzazione (tappa 5)
    mir.emit.x86_64.pas      selezione delle istruzioni x86-64
    mir.emit.arm64.pas       selezione delle istruzioni arm64
    mir.splice.pas           sostituzione per routine nell'assembly di upstream
  src/test/pascal/           test di unità sull'IR e test differenziali
  tools/ast-coverage/        guardia: ogni classe di uAST ha un caso di abbassamento
```

### 3.1 L'IR

- **Forma**: tre indirizzi, tipizzato, funzioni fatte di blocchi base con un terminatore esplicito. Registri virtuali illimitati più slot di stack con nome. Non SSA all'inizio: la si costruisce nella tappa 5, quando serve alle ottimizzazioni.
- **Tipi**: `i8 i16 i32 i64 f32 f64 ptr`, più aggregati descritti da dimensione, allineamento e mappa dei campi gestiti. Il tipo sorgente (`TTypeDesc`) resta attaccato come annotazione per debug e ARC.
- **Istruzioni generiche**: aritmetica, confronto, conversione, `load`/`store`, `addr` di slot/globale/campo/elemento, `call` diretta, indiretta, virtuale (slot di vtable) e d'interfaccia (itab), `br`, `condbr`, `switch`, `ret`.
- **Istruzioni che portano la semantica di Blaise**, il punto in cui l'IR ripaga:
  - `retain v, kind` / `release v, kind`, con `kind` preso da `TArcReleaseKind`. Sono istruzioni e non chiamate, così un passo può cancellare le coppie.
  - `boundscheck idx, len` (ADR-0134, ADR-0144, ADR-0145), eliminabile quando dimostrato.
  - `try_enter`/`try_leave`/`landing` come regioni: il backend le traduce oggi in setjmp/longjmp, domani in tabelle, senza toccare l'abbassamento.
  - Gli argomenti di `call` portano già la classe ABI (`RecretClassify` e `TConstArgMode` di upstream), quindi il ritorno di aggregati è deciso una volta sola.
- **Formato testuale** stabile e rileggibile: i test dell'IR sono testo atteso contro testo prodotto, come i test di assembly di upstream.

### 3.2 Migrazione per routine, non per programma

Riscrivere in una volta tutto ciò che i backend emettono (typeinfo, vtable, itab, init delle unit, OPDF, tabelle di unwind) vorrebbe dire rifare 30.000 righe prima di vedere girare un programma. La proposta è uno *strangler* a livello di routine:

1. upstream genera l'assembly dell'intero programma, come oggi;
2. per ogni routine il cui corpo usa solo costrutti che l'IR già copre, `blaise-mir` genera il corpo dall'IR;
3. `mir.splice` sostituisce nel testo il corpo di quelle routine e lascia intatto tutto il resto (metadati compresi);
4. il testo risultante va all'assembler e al linker di upstream.

I nomi coincidono perché `ResolvedEmitName` è calcolato dalla semantica e sta nell'AST. Ogni programma resta quindi eseguibile dal primo giorno, e la copertura cresce un costrutto alla volta, con una percentuale misurabile (routine passate dall'IR sul totale). Un'opzione `--mir-only=<routine>` e una `--mir-skip=<routine>` servono a bisezionare i difetti.

**Da provare**: che i confini di una routine nell'assembly di upstream siano riconoscibili in modo affidabile (etichetta d'ingresso, direttive, letterali locali, tabella di unwind associata). Se non lo sono, l'alternativa è generare un secondo oggetto con le routine dell'IR e scartare i doppioni al link.

### 3.3 Emissione

- **Prima**: i due `mir.emit.*` producono assembly testuale e riusano `AssembleToObject`. Niente duplicazione dell'assembler.
- **Poi** (tappa 6): emissione binaria diretta, cioè la debolezza 2 della valutazione. Richiede un'API dell'assembler a livello di istruzione che oggi non è pubblica (`EncodeInstruction` sta nella sezione implementation): o la espone l'autore, o si scrive un codificatore nostro. È il primo punto in cui conviene chiedere qualcosa a upstream.

## 4. Front-end non monolitico

Qui va detto con chiarezza: **spezzare `uSemantic.pas` significa modificare `uSemantic.pas`**. Senza fork non si può fare sul file; si possono fare tre cose, in ordine di utilità.

### 4.1 Rendere modulare tutto ciò che sta a valle (nostro, subito)

- `mir.visit`: dispatch per classe di nodo tramite tabella, costruita una volta. Sostituisce per il nostro codice le catene di `is` (387 nel backend x86-64, 371 in arm64, 508 nella semantica).
- L'abbassamento è diviso per area fin dall'inizio (dichiarazioni, istruzioni, espressioni, chiamate, ARC, eccezioni): nessun file sopra le 2.000 righe, nessuna procedura sopra le 150, come regola verificata da un test.
- I backend si riducono a selezione delle istruzioni: la logica oggi duplicata nei due backend esiste una volta sola, nell'abbassamento.

Il front-end di upstream resta monolitico al suo interno, ma diventa una scatola con un'uscita ben definita (AST annotato) e un solo consumatore strutturato.

### 4.2 Una mappa di scomposizione, tenuta come programma e non come patch

`TSemanticAnalyser` ha 449 metodi in 30.186 righe. I prefissi danno già i confini (verificato):

| Componente proposto | Metodi oggi | Circa |
|---|---|---|
| Analisi di dichiarazioni, istruzioni, espressioni | `Analyse*` | 84 |
| Risoluzione dei tipi | `Resolve*`, `Infer*`, `Same*`, `Retype*` | 34 |
| Tabella e visibilità | `Lookup*`, `Find*`, `Define*`, `Register*` | 31 |
| Controlli e rifiuti | `Check*`, `Reject*`, `Validate*`, `Warn*` | 36 |
| Generici | `Instantiate*`, `Subst*`, `Bind*` | 21 |
| Costanti | `Const*`, `Fold*`, `Eval*` | 17 |
| Riferimenti incrociati | `Note*` | 13 |
| Riscritture dell'AST | `Lower*` | 12 |

Poiché `{$I}` non esiste, la divisione richiede classi collaboratrici con un contesto condiviso (tabella dei simboli, unit corrente, diagnostica), non file inclusi.

La mappa si scrive come **script di trasformazione** (`tools/split-semantic`): legge `uSemantic.pas` al commit fissato, sposta i metodi per nome secondo una tabella di regole, genera le unit divise in una cartella di build. I metodi che nessuna regola copre restano nel nucleo, così un metodo nuovo di upstream non rompe lo script. Non essendo una patch, non va riallineata: si rilancia. La prova che non cambia il comportamento è quella di upstream stesso: fixpoint e `TestRunner`.

Serve a due cose: misurare quanto la divisione è davvero meccanica (i campi privati condivisi diranno dove non lo è) e avere, in qualunque momento, una proposta aggiornata all'ultimo master da mostrare all'autore.

### 4.3 Portarla a upstream (dell'autore, quando vuole)

`CONTRIBUTING` chiede: discussione prima del codice, richieste sotto le 1.500 righe, un solo argomento per richiesta, fixpoint verdi su ogni piattaforma. La divisione di 4.2 si presta: un componente per richiesta, nessun cambio di comportamento. Si apre una Discussion con la mappa e i numeri; se l'autore accetta, lo script produce la serie.

Restano dell'autore, e fuori da questo piano: l'identità strutturale dei generici (#171) e il recupero dagli errori. Sono cambi di comportamento dentro la semantica e non si possono fare dall'esterno.

## 5. Tappe

Le durate sono stime per una persona a tempo parziale con assistenza, da rivedere dopo la tappa 0.

| Tappa | Contenuto | Criterio di uscita | Stima |
|---|---|---|---|
| 0. Spike | Repository, submodule, driver minimo che carica, analizza e collega riusando upstream senza generare nulla di suo; prova dei confini di routine nell'assembly; prova di `Register` sul registro dei target | Un hello world compilato da `blaise-mir` identico a quello di upstream; i tre «da provare» chiusi | 1 settimana |
| 1. IR | `mir.types`, `mir.instr`, `mir.build`, `mir.print`, `mir.verify`, con test | IR scritto a mano stampato, riletto e verificato | 2 settimane |
| 2. Prima fetta | Routine con soli interi, locali, `if`/`while`/`for`, chiamate dirette; emissione x86-64; splice | Fibonacci e ciclo aritmetico dei benchmark passano dall'IR con uscita uguale | 3 settimane |
| 3. Copertura | Stringhe e ARC, record e aggregati, array con controlli, classi e chiamate virtuali, interfacce, eccezioni, closure, generici istanziati | 90% delle routine del compilatore passa dall'IR; suite differenziale verde | 2-3 mesi |
| 4. arm64 | `mir.emit.arm64` | Stessa suite su macOS arm64 | 3-4 settimane |
| 5. Ottimizzazioni | SSA, cancellazione di coppie retain/release, eliminazione dei controlli dimostrati, allocazione dei registri linear-scan comune | Meno chiamate a `_StringRelease` nell'auto-compilazione (oggi circa 350 milioni secondo upstream); Fibonacci sotto FPC `-O2` | 2 mesi |
| 6. Autonomia | Metadati dall'IR, emissione binaria, niente splice | Il compilatore compilato tutto dall'IR compila sé stesso e lo stadio 2 è uguale allo stadio 3 | 2 mesi |

La divisione del front-end (4.2) è indipendente e può partire dopo la tappa 1; vale circa due settimane.

## 6. Seguire upstream senza patch

- `upstream.pin` contiene il commit di upstream su cui `blaise-mir` è verde. È lo stesso schema di `toolchain.version` nel progetto Pascal Server Pages.
- **Compilatore usato per costruire**: quello prodotto dal commit fissato (`pasbuild compile -m blaise-compiler`), non una release. I sorgenti del master possono usare costrutti più recenti della 0.16.2.
- **Lavoro notturno**: porta il submodule a `origin/master`, ricostruisce il compilatore, ricostruisce `blaise-mir`, lancia la suite. Se è verde, aggiorna il pin da solo. Se è rosso, il pin resta dov'è e resta un rapporto: quale unit non compila o quale programma diverge.
- **Suite differenziale**: ogni programma è compilato due volte, da upstream e da `blaise-mir`; si confrontano uscita e codice di ritorno. Il corpus sono i programmi dei test e2e di upstream (`compiler/src/test/pascal/cp.test.e2e.*.pas`, estratti dai blocchi di testo), `tests/integration` e il compilatore stesso.
- **Guardia sulla forma dell'AST** (`tools/ast-coverage`, sul modello di `tools/bif-coverage`): legge `uAST.pas` e fallisce se una classe di nodo o un campo `Resolved*` non ha un caso nell'abbassamento. Un nodo nuovo di upstream diventa una riga in un elenco, non un errore silenzioso.
- **Degradazione sicura**: una routine con un nodo che l'IR non conosce resta al backend di upstream (3.2). Un cambio di upstream abbassa quindi la percentuale di copertura, non rompe i programmi.

Costo atteso da mettere in conto: a questo ritmo di upstream, qualche ora la settimana per riallineare l'abbassamento. È lavoro in avanti su codice nostro, non risoluzione di conflitti.

## 7. Verso upstream

- Aprire una Discussion dopo la tappa 2, con il progetto dell'IR e i primi numeri: l'autore ha già scritto di volere un MIR per l'elisione ARC, quindi l'argomento è suo.
- Scrivere fin da subito secondo le regole di upstream (intestazione di licenza Apache-2.0 con eccezione, indici da 0, `()` sulle chiamate senza argomenti, blocchi di testo `'''`, test prima del codice), così il codice è offribile senza riscritture.
- Se un giorno diventa un contributo: ogni commit va firmato da una persona (`Signed-off-by`), un assistente si dichiara con `Assisted-by:` e non con `Co-Authored-By` (`docs/coding-assistants.adoc`).
- Le tre richieste piccole che ridurrebbero di più il nostro costo, da proporre come issue separate: estrarre il driver da `Blaise.pas` in una unit; rendere aperto `TBackendKind`; esporre la codifica delle istruzioni dell'assembler.

## 8. Rischi

| Rischio | Effetto | Contromisura |
|---|---|---|
| L'autore introduce un suo IR | Il nostro diventa ridondante | Discussion presto (tappa 2); abbassamento e test restano riusabili come prova di equivalenza |
| I confini di routine non sono separabili nel testo | Lo splice non regge | Variante a oggetto separato; si decide nella tappa 0 |
| Semantica implicita nei backend non scritta nell'AST | Divergenze difficili da trovare | Suite differenziale, bisezione con `--mir-only`, confronto sull'auto-compilazione |
| Deriva dell'AST più veloce della nostra copertura | Copertura in calo | Guardia `ast-coverage`, degradazione per routine |
| Cambio di ABI del runtime (layout di stringhe, vtable) | Codice dell'IR errato | Costanti lette dalle unit di upstream (`STR_LIT_HDR`, `STR_LEN_OFS`), mai ricopiate |

## 9. Esito della tappa 0 (15 dicembre 2026)

Repository: `~/IdeaProjects/blaise-mir`, upstream come submodule a `4b1f5ce3`. Nessun commit ancora fatto. Prova ripetibile: `./tests/check.sh --self`.

| Punto da provare | Esito |
|---|---|
| Driver ridotto che riusa upstream | Riuscito. `BlaiseMir.pas` (367 righe) produce un assembly identico a upstream e un binario identico byte per byte, anche compilando il compilatore stesso (6.969.936 byte) |
| Confini di routine nell'assembly | Riconoscibili: ogni routine chiude con `.type Nome, @function`. Trovate tutte le 4.742 del compilatore |
| Sostituzione del corpo di una routine | Riuscita su una routine senza slot gestiti (`Fib` riscritta a mano, stessa uscita) |
| `Register` sul registro dei target | Non provato: con il driver proprio non serve più |

Tre cose emerse che cambiano il piano:

1. **La tabella di unwind lega 3.402 routine su 4.742 (72%).** La sezione `blaise_unwind` cita etichette interne alla routine (`.Lunw_s`, `.Lunw_c`, `.Lunw_e`, `.Lexit`) e gli offset nel frame degli slot gestiti. `mir.splice` oggi rifiuta queste routine. La prima fetta (tappa 2) può restare sulle 1.340 libere, ma la tappa 3 deve cominciare da qui: o l'emettitore dell'IR rispetta quel contratto (stesse etichette, stessi offset), o riscrive anche i record di unwind della routine sostituita. Va deciso leggendo `uUnwindFacts.pas`.
2. **Il link di upstream richiama l'eseguibile corrente come compilatore** per costruire gli oggetti dell'RTL mancanti. `blaise-mir` gira quindi la chiamata al compilatore di upstream del submodule. Funziona, ma è un accoppiamento da tenere d'occhio.
3. **Il driver ricopia logica di `Blaise.pas`**: la classificazione delle librerie di link (una svista lì ha prodotto un eseguibile dinamico invece che statico, colta dal confronto binario) e l'ordine di analisi delle unit. Sono le parti che invecchieranno; il confronto byte per byte con upstream a ogni cambio di pin è la guardia. Non gestiti ancora: unit come sorgente principale, oggetti precompilati nel percorso, cicli di uso tra implementazioni.

Costo misurato dello splice: circa 2,5 secondi in più sull'auto-compilazione (25,4 s contro 22,8 s), per la scansione di 1,6 milioni di righe di assembly.

## 10. Esito delle tappe 1 e 2 (15 dicembre 2026)

Stato in `~/IdeaProjects/blaise-mir`: 34 test di unità verdi (`./tests/unit.sh`), verifiche su programmi interi verdi (`./tests/check.sh --self`).

**Tappa 1, IR.** `mir.types`, `mir.instr`, `mir.build`, `mir.print`, `mir.parse`, `mir.verify`. Il verificatore controlla struttura dei blocchi, tipi, forma di ogni istruzione e che ogni registro sia assegnato prima dell'uso su tutti i percorsi. Rispetto alla sezione 3.1 mancano ancora le regioni `try`: vanno progettate insieme al contratto di unwind.

**Tappa 2, prima fetta.** `mir.lower` abbassa routine indipendenti con parametri e locali `Int64` e `Boolean`, flusso di controllo completo (`if`, `while`, `repeat`, `for`, `Exit`, `Break`, `Continue`), aritmetica senza divisione e chiamate dirette. `mir.emit.x86_64` genera il codice senza allocazione dei registri. Opzioni del driver: `--mir`, `--mir-report`, `--emit-mir`, `--mir-only`.

| Misura | Risultato |
|---|---|
| Programma di prova `intmath.pas` | 9 routine su 9 dall'IR, uscita identica a upstream |
| Compilatore di upstream con `--mir` | 8 routine su 890 dall'IR; il compilatore che ne esce compila in modo identico |

Il criterio di uscita della tappa 2 (Fibonacci e ciclo aritmetico dall'IR con uscita uguale) è soddisfatto. La copertura sul codice reale è dello 0,9%, come atteso: dice dove va il lavoro della tappa 3. Cosa trattiene le 882 routine rimaste a upstream:

| Motivo | Routine |
|---|---|
| Tipo di un parametro non coperto (classi, `Pointer`, `Int32`, `Float64`) | 390 |
| Parametri `const`, `var`, `out` o array aperti (in gran parte stringhe `const`) | 383 |
| Tipo del risultato non coperto | 50 |
| Più di sei parametri | 16 |
| Tutto il resto (locali, `div`, `raise`, `case`, globali) | 43 |

Il conteggio riguarda solo le routine indipendenti: i metodi delle classi non sono ancora nemmeno candidati.

**Ordine consigliato per la tappa 3**, dal rapporto qui sopra:

1. Interi di ogni ampiezza e puntatori, con `div`, `mod` e scorrimenti (serve leggere come upstream tratta la divisione per zero, ADR-0035).
2. Riferimenti a classi come valori opachi, accesso ai campi, chiamate di metodi statici e virtuali; a quel punto i metodi diventano candidati.
3. Parametri `const` e `var`, variabili globali.
4. Stringhe e ARC: qui entra il contratto con la tabella di unwind (sezione 9, punto 1), perché ogni routine con un locale gestito ci finisce dentro.
5. Record, array, `case`, eccezioni.

Limiti noti di ciò che era stato scritto (aggiornati nella sezione 11):

- Il codice generato è più lento di quello di upstream: ogni registro dell'IR vive in memoria. È voluto fino alla tappa 5.
- I due dubbi iniziali sul ciclo `for` a `High(Int64)` e sugli operatori `and`/`or` tra Booleani sono stati chiusi leggendo il backend di upstream: l'IR ora ne ricalca il comportamento (un passo in più all'uscita dal test finale, valutazione in corto circuito).

## 11. Stato della tappa 3 (15 dicembre 2026)

Stato in `~/IdeaProjects/blaise-mir` al commit `6d64f54`: 64 test di unità verdi, 16 verifiche su programmi interi verdi (`./tests/check.sh --self`), nessun file di upstream modificato.

| Incremento | Routine del compilatore dall'IR |
|---|---|
| Tappa 2 (`Int64`, `Boolean`) | 8 su 890 |
| Interi di ogni ampiezza, `div`/`mod`, scorrimenti, `case`, `Inc`/`Dec`, parametri `var`/`out` | 67 su 890 |
| Riferimenti a classi e stringhe con ARC, riscrittura della tabella di unwind | 80 su 890 |
| Metodi (anche costruttori e distruttori), campi, chiamate statiche e virtuali, `inherited`, proprietà con getter/setter | 473 su 3193 |
| Temporanei usati come ricevitore rilasciati a fine istruzione | 477 su 3193 |
| Letterali stringa, `Length`, uguaglianza tra stringhe, cast tra classi e puntatori, `is` | 742 su 3193 |
| Proprietà indicizzate (`Lista.Items[I]`), stringhe temporanee in `Length` e nei confronti | 910 su 3193 |
| Chiamate a costruttore, `Free`, `raise` | 1154 su 3193 |
| Concatenazione e funzioni di stringa del runtime (`Copy`, `Pos`, `SameText`, `IntToStr`, `UpperCase`, `LowerCase`, `Trim`, `Chr`, `StrToInt`) | 1546 su 3193 |
| Argomenti passati per riferimento | 1663 su 3193 (52%) |
| `try`/`finally`, `try`/`except`, `raise;` (progetto alla sezione 12) | 1725 su 3193 |
| `Format` | 1957 su 3193 |
| Parametri oltre il sesto (sullo stack), `S[I]`, `X in [letterale]` | 2238 su 3193 (70%) |
| Campi come destinazione (`Inc`/`Dec`, argomenti `var`/`out`), confronto con l'oggetto restituito da una chiamata | 2331 su 3193 (73%) |
| Record semplici: locali, parametri, campi, copie (progetto alla sezione 13) | 2381 su 3193 (75%) |
| Campi di record con contenuto gestito, raggiunti per indirizzo | 2478 su 3193 (78%) |
| Variabili globali: lettura, scrittura, `Inc`/`Dec`, per riferimento, campi (sezione 14) | 2501 su 3193 (78%) |
| `Free` su campi di altri oggetti e parametri `var`, risultato di chiamata in un campo non trattenuto, metodi su parametri `var`, `SizeOf`, routine di percorso e file | 2586 su 3193 (81%) |
| Array che sono campi: elementi letti e scritti con i controlli sui limiti, `Length`/`High`/`Low`, `SetLength` (sezione 15) | 2639 su 3193 (83%) |
| Puntatori: `PChar`, aritmetica, `P^` letto e scritto, cast tra puntatori, `Inc`/`Dec`, `OrdAt` | 2688 su 3193 (84%) |
| Costanti stringa, `PChar` di una stringa, cast tra puntatori e interi a 64 bit | 2727 su 3193 (85%) |
| `Write`/`WriteLn`, membri `static` (metodi e variabili), `ClassName`; celle del frame condivise (sezione 16) | 2764 su 3193 (87%) |

Il denominatore è passato da 890 a 3193 quando i metodi delle classi sono diventati candidati. A ogni incremento il compilatore di upstream costruito con `--mir` ricompila se stesso in modo identico, byte per byte, al compilatore costruito da upstream.

**Come è fatto.**

- *ARC.* Un valore gestito vive in uno "slot gestito" del frame (`slot $s 8 8 managed class|string`): nullo all'ingresso, rilasciato nel blocco d'uscita. Le regole di retain/release sono quelle di upstream, verificate sull'assembly che genera.
- *Tabella di unwind.* `mir.unwind` legge il blocco `blaise_unwind` prodotto da upstream e `mir.splice` lo riscrive con i record delle routine sostituite, così un'eccezione che attraversa un frame dell'IR rilascia gli stessi oggetti.
- *Temporanei.* Il risultato di una chiamata passato come argomento è rilasciato al ritorno della chiamata; quello usato come ricevitore (`Crea().Metodo()`, `Crea().Campo`) vive fino alla fine dell'istruzione, o della condizione di un'istruzione composta, ed è rilasciato dall'ultimo al primo.
- *Letterali e tipi.* L'IR non emette ancora dati: un letterale stringa è l'etichetta che upstream gli ha dato nel suo pool, e `is` usa il simbolo `typeinfo_…` di upstream. Se l'etichetta non c'è, la routine resta a upstream.

**Un difetto trovato in upstream.** Il test dei temporanei ha mostrato che upstream (0.17.0-SNAPSHOT, `4b1f5ce3`) valuta male un `case` il cui selettore tiene in vita un temporaneo:

```pascal
case Mk(15).N() of      { Mk crea un oggetto, N restituisce 15 }
  15: WriteLn('fifteen');
else
  WriteLn('else');      { upstream stampa questo }
end;
```

Il rilascio del temporaneo sovrascrive il registro che tiene il selettore. L'IR dà il risultato giusto, quindi il costrutto è fuori dal confronto differenziale. Il programma minimo è in `~/IdeaProjects/blaise-mir/tests/upstream-bugs/case-selector-temporary.pas`, pronto se lo si vuole segnalare all'autore.

**Un errore mio, trovato dall'auto-ricompilazione.** Leggendo un campo dal risultato di una chiamata (`Crea().Nome`) il valore veniva trattato come un riferimento già posseduto, quindi salvato senza retain. Era entrato con l'incremento dei temporanei e nessun programma di prova lo esercitava: lo ha fatto emergere solo il compilatore che ricompila se stesso, due incrementi dopo. È corretto e `temps.pas` ora lo copre. La lezione vale per tutto il progetto: i programmi di prova vedono solo ciò che esercitano, l'auto-ricompilazione è la rete più larga ma non è una prova di correttezza.

**Il controllo incrociato sulla proprietà.** Upstream espone la propria regola su chi possiede un valore gestito (`ArcExprOwnsRef`, in `blaise.codegen`). L'abbassamento ora la interroga per ogni espressione gestita: se la sua risposta e quella di upstream differiscono, la routine resta a upstream. È la difesa diretta contro la classe di errore descritta qui sopra; al primo giro ha subito segnalato un secondo flag rimasto impostato (innocuo: finiva in un rifiuto).

**Altri punti di come è fatto.**

- *Costruttori.* `T.Create(Args)` alloca l'istanza, imposta la vtable e prende il riferimento del risultato prima che parta il corpo del costruttore. Nel frattempo l'istanza sta in uno slot gestito: se il costruttore solleva un'eccezione viene rilasciata, come in upstream.
- *Stringhe del runtime.* Concatenazione, `Copy`, `IntToStr` e simili restituiscono una stringa che nessuno possiede ancora. L'IR prende subito il primo riferimento e da lì la tratta come il risultato di una chiamata. Upstream fa retain e release in momenti diversi ma con lo stesso effetto.
- *Argomenti per riferimento.* Una variabile tenuta in un registro non ha indirizzo: quando una chiamata lo chiede, la routine viene abbassata di nuovo con quella variabile in uno slot del frame, letta e scritta all'ampiezza del suo tipo.

**Cosa trattiene le 862 routine rimaste a upstream** (una routine conta per il primo costrutto non coperto che incontra; conteggio al commit `Lower fields as places and comparisons with a call's object`):

| Motivo | Routine |
|---|---|
| Tipi non coperti di parametri, locali, risultati (record, `Float64`, array, insiemi, interfacce, tipi procedurali) | 225 |
| Campo di un valore che non è un'istanza di classe (record) | 106 |
| Variabili globali e costanti tipizzate | circa 62 |
| Indice su array (statici, dinamici, aperti) | circa 46 |
| `Free` su ricevitori diversi da un locale o un campo di `Self` | 34 |
| Campo del risultato di una chiamata verso un riferimento non trattenuto | 31 |
| Routine con routine annidate | 28 |
| Altre funzioni incorporate (`SizeOf`, `SetLength`, `High`, `OrdAt`, `Length` su array…) | circa 120 |
| Il resto (membri di classe, cast, aritmetica non intera, casi singoli) | circa 210 |

**Prossimi passi della tappa 3**, nell'ordine in cui rendono di più: record (campi, parametri, locali: è il prossimo passo che richiede un progetto, perché un record è un aggregato passato e restituito per indirizzo); variabili globali; array dinamici e statici; `Free` e campi sul risultato di una chiamata; routine annidate. Le tappe 4 (arm64), 5 (allocazione dei registri e ottimizzazioni) e 6 (autonomia) non sono iniziate, e nemmeno la parte del piano sul front-end modulare (sezione 4).

**Le perdite di memoria.** Le verifiche confrontavano solo l'output, e una stringa mai rilasciata non stampa nulla. Dal 15 dicembre 2026 `tests/heapcount.sh` conta, con gdb, gli ingressi nelle routine di allocazione e di rilascio del runtime, e `check.sh` confronta: per ogni programma di prova, i quattro conteggi tra la build di upstream e quella dell'IR; con `--self`, i blocchi ancora allocati a fine compilazione tra il compilatore senza IR e quello con le routine dell'IR. Il primo confronto ha trovato una differenza vera: `S := S + X` su un locale, che upstream trasforma in `_StringAppend` (crescita sul posto) e l'IR concatenava copiando ogni volta. Non era una perdita ma un costo quadratico; ora l'IR segue la stessa regola, chiedendola a upstream (`InPlaceAppendTail`). Due avvertenze sulla misura. Il confronto va fatto tra binari costruiti allo stesso modo: il compilatore di bootstrap in `upstream/compiler/target` non è lo stesso binario e dà conteggi diversi. E i totali dipendono dalla cartella di lavoro: compilando un programma con `uses` il compilatore la elenca, con tre allocazioni (poi liberate) per ogni file presente, quindi un file di output lasciato da un'esecuzione sposta di tre il conteggio della successiva. Verificato aggiungendo e togliendo un file: +3 e ritorno al valore di prima. Altre due cose spostano i conteggi senza che c'entri l'IR: alla prima esecuzione ogni binario del compilatore costruisce la propria cache del runtime (circa 950 allocazioni in più), e sorgenti del runtime presi da percorsi diversi (`--rtl-src` contro la configurazione personale) spostano un blocco da una classe di dimensione all'altra. Per questo `check.sh` esegue una volta entrambi i compilatori con le stesse opzioni prima di contare; a quel punto i quattro conteggi coincidono esattamente (550210, 681, 549793, 677 su `formats.pas`). La misura copre solo i percorsi che i programmi eseguono: un ramo d'errore mai percorso resta non verificato.

**Il debugger.** `opdebugger` (https://github.com/graemeg/opdebugger, dello stesso autore di Blaise) è clonato in `~/IdeaProjects/opdebugger`, non modificato, e si costruisce con il compilatore fissato: `PATH=<blaise-mir>/upstream/compiler/target:$PATH pasbuild compile -m pdr-cli`. Il suo `pdr` legge le informazioni di debug OPDF che Blaise emette con `--debug-opdf`. `blaise-mir` ora accetta l'opzione: senza routine dell'IR il binario di debug è quello di upstream byte per byte; per una routine sostituita, i dati di upstream (etichette delle istruzioni, posizioni nel frame) descriverebbero un corpo che non c'è più, quindi le righe vengono dalla nuova istruzione IR `line N`, che l'abbassamento mette prima di ogni istruzione sorgente e l'emettitore traduce in un'etichetta, mentre le variabili sono tolte. Con `pdr` si mettono breakpoint, si avanza riga per riga e si legge la pila delle chiamate attraverso le routine dell'IR; `print` e `locals` lì non mostrano nulla. Il passo successivo è dichiarare le variabili: ogni registro dell'IR ha una casa in memoria e ogni slot un offset noto, quindi i dati ci sono già nell'emettitore. `pdr` non sostituisce gdb per il conteggio delle allocazioni, che richiede di contare milioni di passaggi senza fermarsi.

**Quanto costa seguire upstream.** Il progetto separato non richiede né fork né patch, ma non è gratuito: per comportarsi esattamente come upstream, `blaise-mir` ricalca regole interne che upstream non garantisce e può cambiare quando vuole. Sono: i momenti di retain e release, il formato della tabella di unwind, il formato del pool dei letterali e i nomi dei simboli (`typeinfo_…`, `__sN`, i nomi delle routine), la disposizione dei campi e delle vtable, i nomi delle funzioni del runtime (`_StringEquals`, `_IsInstance`, `_ClassRelease`…). Il rischio non è ancora stato messo alla prova: il pin non è mai stato spostato da `4b1f5ce3`. La difesa è `./tests/check.sh --self` dopo ogni avanzamento del pin: confronta i programmi di prova con upstream e fa ricompilare il compilatore a se stesso, ma segnala solo le differenze sui costrutti che i test esercitano. Dove può, `blaise-mir` si rifiuta invece di indovinare (etichetta o simbolo assente: la routine resta a upstream).

## 12. Progetto delle regioni `try` (15 dicembre 2026)

**Cosa fa upstream.** Un `try` riserva 512 byte nel frame, chiama `_PushExcFrame(buf)` e poi `_blaise_setjmp(buf)`: zero all'ingresso normale, diverso da zero quando un'eccezione vi rientra con `longjmp`. Non c'è un blocco `finally` condiviso: il suo codice è copiato su ogni via d'uscita (fine del corpo, via dell'eccezione, ogni `Exit`, `Break`, `Continue` che lo attraversa), sempre dopo `_PopExcFrame`. Sulla via dell'eccezione il codice prende `_CurrentException()`, toglie il frame, esegue il `finally` e chiama `_Reraise`. Per `try`/`except` il gestore prova ogni clausola `on` con `_IsInstance`; se nessuna corrisponde rilancia. L'analizzatore semantico ha già fatto il resto prima che l'IR veda l'albero: ogni gestore ha una variabile (nascosta se manca) dichiarata tra i locali, e il suo corpo è avvolto in un `try`/`finally` che la rilascia.

**Le tre scelte.**

1. *Un terminatore dedicato, non una chiamata.* `try $slot, corpo, gestore` spinge il frame d'eccezione che vive nello slot e prosegue in `corpo`; finché il frame resta spinto, un'eccezione entra in `gestore`. `_PopExcFrame`, `_CurrentException` e `_Reraise` restano chiamate normali. Scrivere `setjmp` come chiamata seguita da un salto condizionato darebbe lo stesso codice oggi, ma nasconderebbe il fatto che conta domani: all'ingresso di `gestore` i registri hanno il valore che avevano *al momento dell'eccezione*, non alla fine del blocco che contiene `try`. Oggi è vero gratis, perché ogni registro dell'IR vive in memoria; l'allocatore della tappa 5 dovrà tenere in memoria, dentro la regione, ogni registro vivo all'ingresso di un gestore. Il terminatore è il punto in cui potrà leggerlo.
2. *Il `finally` si copia, come fa upstream.* L'abbassamento tiene la pila dei `try` aperti; un'uscita non locale toglie i frame dal più interno e inserisce il codice dei `finally` che attraversa. Stessa struttura di upstream, quindi stessi momenti.
3. *I temporanei si rilasciano all'ingresso del gestore.* In upstream un temporaneo in vita durante la chiamata che solleva è un "intervallo" della tabella di unwind, e il runtime lo rilascia anche nel frame che gestisce l'eccezione. Nell'IR i temporanei sono slot, che in quel frame il runtime non tocca (sono come i locali, che devono sopravvivere). Quindi il gestore, come prima cosa, rilascia gli slot temporanei creati dentro il corpo del `try`: quelli vuoti contengono nil e il rilascio non fa nulla.

**Regole del verificatore.** Lo slot di `try` esiste, non è gestito, misura almeno 512 byte con allineamento 16; i due blocchi esistono. Per l'assegnazione definita un registro è assegnato all'ingresso del gestore solo se lo era già al `try`.

**Cosa resta fuori, per ora.** `Exit` dentro un blocco `finally`, e `Break`/`Continue` che ne escono: sulla via dell'eccezione scartano l'eccezione in volo, un caso che upstream tratta a parte. La routine resta a upstream.

## 13. Progetto dei record (15 dicembre 2026)

**Cosa fa upstream.** Un record viaggia sempre per indirizzo. Un parametro per valore o `const` arriva come puntatore e la routine ne fa subito una copia privata nel proprio frame (`memcpy`), anche se è `const`; `var` e `out` lavorano sul record del chiamante. Un record locale è un blocco del frame azzerato all'ingresso (`memset`). L'assegnazione tra record è una `memcpy`. Un campo è l'indirizzo del record più l'offset; un campo che è a sua volta un record è un indirizzo.

**La scelta: nell'IR un record è il suo indirizzo.** Non servono tipi aggregati nell'IR: un valore di tipo record è un `ptr`, lo spazio è uno slot del frame della dimensione giusta, la copia è una chiamata a `memcpy`. Ne segue quasi tutto senza codice dedicato: leggere una variabile record dà il suo indirizzo, "caricare" un campo record dà l'indirizzo del campo, "scrivere" un record copia i byte, passare un record come argomento passa l'indirizzo, e l'accesso a un campo è lo stesso calcolo che per un oggetto (indirizzo più offset). Un'IR con aggregati come valori servirebbe solo a un ottimizzatore che volesse spezzare i record in registri; non è un bisogno di oggi e si può aggiungere sopra.

**Il perimetro: solo record "semplici".** Un record che contiene stringhe, oggetti, interfacce o array dinamici non si copia con `memcpy`: ogni campo gestito va trattenuto e rilasciato, e il record va pulito all'uscita e durante l'unwind. La domanda "è semplice?" è girata a upstream (`ArcTypeHasManagedContent`), così i due lati non possono divergere. Ma la distinzione riguarda la *copia*, non l'*accesso*: leggere o scrivere un campo di un record con contenuto gestito è lo stesso calcolo di indirizzo, e scrivere un suo campo stringa segue le regole di un campo di oggetto. Quindi un record con contenuto gestito è ammesso dove è solo un indirizzo (campo di un oggetto, parametro `var`, argomento passato a un'altra routine) e rifiutato dove andrebbe copiato o posseduto dal frame (locale, parametro per valore o `const`, assegnazione dell'intero record, argomento `out`). Restano a upstream anche le funzioni che restituiscono un record (upstream passa un puntatore nascosto alla destinazione) e i metodi dei record.

**Cosa resta fuori, per ora.** Confronto tra record; record globali; elementi di array di record; puntatori a record (`P^.Campo`).

## 14. Variabili globali (15 dicembre 2026)

Per upstream una variabile di modulo è un indirizzo fisso, letto e scritto con le stesse regole di conteggio dei riferimenti di un campo di oggetto: nell'IR è `symaddr` più gli stessi `LoadAt`/`StoreAt` dei campi, quindi nessuna istruzione nuova.

**Il punto delicato è il nome dell'etichetta.** Upstream la sceglie con regole interne al suo backend (nome nudo per il programma e le unità del runtime, prefisso dell'unità per le altre, `__pv_` se una routine ha lo stesso nome, e una precedenza tra unità che dichiarano lo stesso nome). Ricopiare quelle regole sarebbe il tipo di duplicazione che si rompe a ogni spostamento del pin. Quindi `blaise-mir` **non decide**: cerca nell'assembly di upstream le etichette candidate (nome nudo, `__pv_` + nome, prefisso di ciascuna unità + nome) e procede solo se ne esiste **esattamente una** e non è il nome di una routine. Due unità con una variabile omonima danno due candidate, e la routine resta a upstream.

**Fuori, per ora:** `threadvar`, variabili scritte con il qualificatore dell'unità, variabili di classe, chiamate di metodo su un oggetto globale (non se ne conosce il tipo senza la tabella dei simboli), costanti tipizzate e stringhe costanti.

## 15. Array (15 dicembre 2026)

**Cosa fa upstream.** Un array dinamico è un puntatore ai suoi elementi (`nil` se vuoto), con la lunghezza negli 8 byte che li precedono; un array statico è un blocco di dimensione fissa. I controlli sui limiti sono di due tipi diversi:

- per un array **dinamico** il controllo è nel codice dell'accesso: puntatore non nullo e indice minore (senza segno) della lunghezza, altrimenti `_Raise_RangeError`;
- per un array **statico** il controllo è messo dalla semantica *attorno all'indice*, come chiamata a una routine interna `__IndexCheck(I, Lo, Hi)` il cui valore è l'indice; un indice costante è controllato in compilazione e non genera codice.

Nell'IR non servono istruzioni nuove: indirizzo dell'elemento = base + (indice − limite inferiore) × dimensione, poi gli stessi `LoadAt`/`StoreAt` dei campi, quindi gli elementi contati (stringhe, oggetti) seguono le regole dei campi e gli elementi record sono un indirizzo.

**L'ordine di valutazione nella scrittura è diverso per tipo, ed è ricopiato.** Per un array dinamico: indice, primo controllo, valore, poi l'array viene *riletto e ricontrollato* (calcolare il valore può averlo sostituito), infine la scrittura. Per un array statico: valore, poi indice con il suo controllo.

**Il perimetro.** Solo array che sono **campi** (di `Self` o di un altro oggetto): lì l'array non è posseduto dal frame, quindi non serve conteggio dei riferimenti sull'array stesso. L'indice non deve contenere chiamate (l'ordine di upstream in quel caso non è stato verificato). `SetLength` passa al runtime la routine che gestisce gli elementi contati, per stringhe e oggetti; altri elementi contati sono rifiutati.

**Fuori, per ora:** array locali e parametri (serve il conteggio dei riferimenti dell'array e la sua voce nella tabella di unwind: il tipo `akDynArray` esiste già nell'IR), array aperti (`array of T` come parametro, che viaggia come coppia puntatore e `High`), array globali, array a più dimensioni.

## 16. La dimensione dei frame (15 dicembre 2026)

**Il guasto.** Tolto l'ultimo ostacolo a `TX86_64Backend.EmitExprToEax` (l'emettitore ricorsivo delle espressioni, una delle routine più lunghe del compilatore), il compilatore costruito dall'IR andava in *segmentation fault* compilando qualsiasi programma. L'ha trovato l'auto-ricompilazione di `check.sh --self`; la routine è stata individuata per bisezione con `--mir-range` (12 ricostruzioni).

**La causa.** Nessun errore di traduzione: lo stack. L'emettitore teneva ogni registro dell'IR in una cella propria del frame, quindi il frame cresceva con la lunghezza della routine: per quella routine **107.344 byte per attivazione, contro i 480 di upstream**. Essendo ricorsiva, esauriva gli 8 MB di stack.

**Il rimedio: `mir.homes`.** Quasi tutti i registri sono il valore di un passo di un'espressione: definiti una volta, letti più avanti nello stesso blocco e mai più. Un registro così è morto dopo l'ultimo uso e la sua cella può servire al successivo. Il passo assegna a questi registri celle prese da una riserva che ogni blocco ricomincia da capo; ogni altro registro (un parametro, uno assegnato più volte, uno letto in un altro blocco o prima della sua definizione in un ciclo) tiene una cella sua. La cella scritta da un'istruzione non è mai una di quelle che legge. È indipendente dal processore, quindi servirà tale e quale ad arm64.

**Il risultato.** Quella routine scende a **7.648 byte** per attivazione e il compilatore dall'IR ricompila sé stesso identico.

**La misura su tutto il compilatore.** Confrontando il frame di ogni routine nei due binari (4.889 routine con un frame, 2.705 con dimensione diversa): la somma dei frame è **561.472 byte con l'IR contro 685.184 di upstream**, e il rapporto mediano è 0,5: di norma il frame dell'IR è più piccolo, perché upstream riserva spazio che l'IR non usa. Le eccezioni sono poche e grosse:

| Routine | Frame IR | Frame upstream |
|---|---|---|
| `TX86_64Backend.EmitStmtBody` | 14.944 | 4.640 |
| `TParser.ParseStmt` | 10.416 | 8.624 |
| `TX86_64Backend.EmitExprToEax` | 7.648 | 480 |
| `TArm64Assembler.EncodeInstr` | 5.008 | 352 |

Sette routine superano i 4 KB (upstream ne ha già di quella taglia), 106 superano 1 KB.

**Cosa resta, detto chiaramente.** Per quelle poche routine ricorsive il frame resta più grande di quello di upstream (fino a 16 volte): lì la profondità di ricorsione che lo stack regge è più bassa, e un sorgente con annidamento estremo potrebbe esaurire lo stack con l'IR e non senza. Le verifiche attuali non lo misurano. Il resto di quei frame sono gli slot (un temporaneo contato per ogni risultato di chiamata tenuto fino a fine istruzione, i blocchi di `Format`, i buffer di `try`) e i registri con cella propria: condividerli è il primo lavoro della tappa 5. Conviene anche aggiungere a `check.sh` il confronto dei frame fatto qui a mano.

**Il binario.** Senza allocazione dei registri il codice è più lungo: il compilatore con le routine dell'IR pesa 11,0 MB contro 7,0 MB.

**Una lezione sul metodo.** `check.sh` non ricostruiva `blaise-mir`: dopo una modifica all'emettitore ha verificato il binario vecchio. Ora lo ricostruisce sempre come prima cosa.

## 17. Quanto del codice dell'IR è davvero eseguito dalle verifiche (15 dicembre 2026)

Le percentuali della sezione 11 contano le routine **generate** dall'IR, non quelle **verificate**. L'auto-ricompilazione controlla solo ciò che il compilatore esegue compilando sé stesso su Linux x86-64: il backend arm64, gli scrittori Mach-O e PE, i rami d'errore lì non girano mai.

**La misura.** `blaise-mir --mir-symbols` elenca l'etichetta di ogni routine scritta dall'IR; `tests/ircoverage.sh` mette con gdb un punto d'arresto su ciascuna e conta quelle raggiunte. Sulle 2764 routine del compilatore:

| Verifica | Routine dell'IR eseguite |
|---|---|
| Auto-ricompilazione (`check.sh --self`) | 1337 (48%) |
| Più la suite di test del compilatore costruita attraverso l'IR | 2406 (87%) |
| Mai eseguite da nessuna verifica | 358 (13%) |

Quindi con la sola auto-ricompilazione **metà delle routine generate non era mai stata fatta girare**.

**Il rimedio: le suite di upstream.** Upstream ha 235 unità di test del compilatore (6359 test) che collegano le unità del compilatore, e 99 della libreria standard (1210 test). `tests/suite.sh` costruisce i due programmi di test due volte, con upstream e attraverso l'IR, li esegue nella disposizione di cartelle che si aspettano (ricostruita con collegamenti in una cartella temporanea, senza scrivere nel submodule) e pretende lo stesso resoconto, test per test. Oggi sono identici: la suite della libreria passa tutta (1210 test, 12 ignorati), quella del compilatore ha un solo fallimento, uguale nelle due costruzioni (uno script che qui non trova un comando). Costa circa quindici minuti, quindi è uno script a parte da `check.sh`.

Nei test del compilatore che compilano ed eseguono programmi, il compilatore usato è a sua volta quello costruito attraverso l'IR.

**I limiti di questa prova, detti chiaramente.**

- "Eseguita" non vuol dire "verificata in ogni ramo": conta l'ingresso nella routine.
- Le 358 mai eseguite: 150 tra driver, linker e debug, 72 della libreria standard, 50 del front-end, 33 del backend x86-64, 25 di arm64, 13 Mach-O, 11 del runtime, 4 Windows. Buona parte è codice della libreria collegato ma che il compilatore non chiama mai (per esempio le classi di `Streams`); la suite della libreria standard ne esercita una parte in un altro programma, ma il conteggio qui sopra riguarda solo il binario del compilatore.
- La misura conta le routine eseguite nel processo dei test, non nei compilatori figli che i test lanciano.
- Le suite sono state fatte girare per la prima volta dopo tutti gli incrementi della tappa 3: non hanno trovato differenze, ma fino a quel momento metà del codice generato non era mai girato in una verifica.
- La suite della libreria costruita attraverso l'IR impiega 58 secondi contro 39: il codice dell'IR oggi è più lento (ogni registro vive in memoria). È materia della tappa 5.

**Da qui in avanti** `suite.sh` va lanciato insieme a `check.sh --self` a ogni incremento, e il numero da riferire accanto alla copertura è quello delle routine eseguite, non solo generate.

## 18. Slot riusati (15 dicembre 2026)

Misurando la composizione dei frame più grandi è risultato che erano fatti di slot usati una volta sola: in `EmitStmtBody` 444 temporanei, 246 blocchi di `Format` e 8 buffer di `try` da 512 byte. Ora l'abbassamento li riusa: un temporaneo torna disponibile (per tipo, perché la tabella di unwind registra il tipo di ogni slot) quando chi lo teneva lo ha rilasciato; un blocco di `Format` dopo la chiamata; un buffer di `try` quando l'intera istruzione è stata abbassata. Uno slot libero contiene `nil`, quindi il rilascio fatto all'ingresso di un gestore di eccezioni resta corretto: riguarda gli slot *usati* nel corpo del `try`, presi da un registro degli usi e non più da un intervallo di numeri.

| Routine | Prima | Dopo | Upstream |
|---|---|---|---|
| `TX86_64Backend.EmitExprToEax` | 7.648 | 3.760 | 480 |
| `TArm64Assembler.EncodeInstr` | 5.008 | 4.832 | 352 |

Sopra i 2 KB e oltre tre volte upstream restano solo queste due; ciò che resta sono registri con cella propria, cioè lavoro dell'allocazione dei registri (tappa 5). `tests/frames.sh` fa il confronto e `check.sh --self` fallisce se una routine supera 8 KB e tre volte upstream.

## 19. Primo spostamento del pin (16 dicembre 2026)

Il pin era fermo a `4b1f5ce3` dall'inizio. Spostato a `1d36ee84` (due commit di upstream, nel backend x86-64 e nella semantica, 36 righe aggiunte e 13 tolte nei sorgenti del compilatore). Procedura: checkout nel submodule, ricostruzione di upstream con il binario precedente e poi con sé stesso (punto fisso raggiunto), `./build.sh`, test unitari, `check.sh --self`, `suite.sh`.

**Esito: nessuna modifica necessaria a `blaise-mir`.** Tutte le verifiche passano; le suite di upstream sono salite a 6369 test e danno lo stesso resoconto nelle due costruzioni.

Va letto per quello che è: uno spostamento piccolo, che non ha toccato nessuna delle regole che l'abbassamento ricopia da upstream (conteggio dei riferimenti, nomi dei simboli, disposizione dei campi). Dimostra che la procedura funziona e quanto dura (circa mezz'ora di macchina), non che uno spostamento grande sarà gratuito. Il costo vero si vedrà al primo commit di upstream che cambia una di quelle regole; le suite ora lo rileverebbero.

## 20. `mir.lower.pas` diviso (16 dicembre 2026)

Era a 3.649 righe contro il limite di 2.000 del §4.1. Ora sono cinque unità, una classe per strato, ciascuna erede della precedente:

| Unità | Classe | Contenuto | Righe |
|---|---|---|---|
| `mir.lower.base` | `TLowerBase` | stato, tipi, variabili, load/store con conteggio dei riferimenti, temporanei | 805 |
| `mir.lower.calls` | `TLowerCalls` | ricevitori, argomenti, chiamate, costruttori, routine del compilatore | 715 |
| `mir.lower.expr` | `TLowerExpr` | campi, elementi di array, operatori, stringhe | 872 |
| `mir.lower.stmt` | `TLowerStmt` | assegnazioni, cicli, case, try, raise | 1.060 |
| `mir.lower` | `TLowering` | prologo della routine, `LowerRoutine` | 303 |

Gli strati si chiamano a vicenda: i sette metodi che uno strato basso chiama in uno alto (`LowerExpr`, `StringOperand`, `FieldPlace` e simili) sono dichiarati astratti in `TLowerBase`. Verifica della divisione: l'IR di tutte le routine del compilatore, stampato prima e dopo, è identico byte per byte.

## 21. Quale totale per la copertura (16 dicembre 2026)

Le percentuali della sezione 11 sono calcolate su tutte le routine del compilatore, 3194 al pin attuale. Tra le 429 rimaste a upstream, **59 sono dichiarazioni esterne**: rimandano a codice scritto altrove e non hanno un corpo. L'IR non potrà mai generarle, quindi quel totale è gonfiato.

| Totale | Routine | Coperte oggi | 90% vuol dire |
|---|---|---|---|
| Tutte (serie storica della sezione 11) | 3194 | 2765 (86,6%) | 2875 |
| Solo quelle con un corpo | 3135 | 2765 (88,2%) | 2822 |

**Regola da qui in avanti:** si riportano sempre entrambi i numeri. Il traguardo della tappa 3 è il 90% delle routine con un corpo (2822), perché è l'unico totale che l'IR può raggiungere; la serie storica resta accanto, così i numeri passati restano confrontabili. Accanto a entrambi va il numero delle routine eseguite dalle verifiche (sezione 17).

## 22. Array dinamici, stringhe ridimensionate, `PChar`, tabelle di costanti (16 dicembre 2026)

**Array dinamici come valori.** Upstream li conta come le stringhe: il blocco ha un contatore, una variabile che lo tiene ha un riferimento, un'assegnazione prende un riferimento sul nuovo valore (tranne quando è il risultato di una chiamata, che arriva già con il suo) e rilascia il vecchio. L'IR aveva già il tipo `akDynArray` riservato; ora è usato: `_DynArrayAddRef`/`_DynArrayRelease`, forma 4 nella tabella di unwind. Con questo passano dall'IR gli array dinamici locali, i parametri (per valore, `const`, `var`), i risultati di funzione, l'assegnazione dell'intero array e il passaggio a un campo. Un parametro `const` è preso in prestito e riceve un posto nel frame solo per essere raggiunto come gli altri.

**`SetLength` di una stringa locale**: `_StringSetLength`, poi la nuova stringa prende il posto della vecchia.

**`P[I]` con `P: PChar`**, in lettura e scrittura: un byte a un puntatore grezzo, senza controlli, nell'ordine di upstream (indice, byte, poi il puntatore).

**Tabelle di costanti** (`const T: array[..] of X = (...)`): lette all'etichetta che la semantica ha già scritto nel nodo (`ConstArraySymbol`), senza indovinarla.

Programmi di prova `dynarrays.pas` e `buffers.pas`: uscita e conteggi di memoria identici.

**Copertura:** 2828 routine dall'IR. Sul totale delle routine con un corpo (3135) è il **90,2%**: il traguardo della tappa 3 (2822) è superato. Sul totale storico (3194) è l'88,5%.

**Non ancora coperti:** array statici locali, array aperti, scrittura di elementi in array globali, `SetLength` di una stringa che è un campo, letterali di array, `Copy`/`Insert`/`Delete` sugli array.

**Eseguite dalle verifiche:** l'auto-ricompilazione esegue 1364 delle 2828; con la suite dei test del compilatore sono almeno 2434 (86.1%), e 394 al più non sono mai eseguite. "Almeno" perché l'elenco delle routine presenti nel binario dei test usato per l'unione è quello della misura precedente: le routine passate dall'IR in questo incremento contano solo se le esegue l'auto-ricompilazione. `suite.sh --coverage` ora salva anche quell'elenco (`target/suite.syms`), così la prossima unione è esatta.

## 23. Tappa 5, primo passo: i valori nei registri di macchina (16 dicembre 2026)

**Ordine delle tappe.** Su decisione dell'utente la tappa 5 viene prima della 4 (arm64): questa macchina è Linux x86-64, un emettitore arm64 non si potrebbe far girare e sarebbe altro codice generato ma non verificato.

**Il punto di partenza.** Ogni registro dell'IR viveva in una cella del frame: ogni istruzione caricava gli operandi dalla memoria e vi riscriveva il risultato. `mir.homes` assegnava già le celle senza sovrapposizioni (una propria per le variabili, un fondo comune per i valori di un solo blocco).

**Il passo.** Le celle più usate, fino a cinque, vivono in un registro di macchina invece che nel frame: `rbx`, `r12`, `r13`, `r14`, `r15`, quelli che una chiamata preserva, così non c'è nulla da salvare intorno alle chiamate. L'uso è contato per istruzione e pesato otto volte per ogni livello di ciclo (un salto all'indietro chiude un ciclo sui blocchi che scavalca). Il prologo salva i registri usati nel frame, ogni `ret` li ripristina. Non è ancora un'allocazione linear-scan: una cella promossa tiene il suo registro per tutta la routine.

**Eccezioni.** Il buffer delle eccezioni di upstream salva tutti quei registri, e upstream stesso tiene variabili in `r14`/`r15` con la regola "nessuna promozione nelle routine con un `try`": una variabile scritta dentro il `try` e letta nel gestore sarebbe vecchia dopo il ritorno dell'eccezione. Qui la regola è la stessa per le variabili; in una routine con un `try` si promuovono solo le celle del fondo comune, i cui valori non escono dal blocco.

**Misura** (auto-compilazione del compilatore, tempo di CPU, minimo di tre):

| Compilatore | Tempo | Dimensione |
|---|---|---|
| Upstream | 21,39 s | 7,0 MB |
| IR, tutto nel frame (`--mir-no-registers`) | 24,20 s (+13%) | 11,0 MB |
| IR con i registri | 21,65 s (+1,2%) | 9,2 MB |

**Cosa non dice questa misura.** Il compilatore è un carico fatto di chiamate e di memoria, dove il codice generato pesa poco: il 13% di partenza era già piccolo. Su codice aritmetico stretto (Fibonacci ricorsivo più un ciclo di moltiplicazioni e scorrimenti, tempo di CPU) la distanza è più grande: upstream 0,57 s, IR con i registri 0,75 s (+32%), IR tutto nel frame 1,06 s (+86%), gcc `-O2` 0,41 s. Il confronto con FPC `-O2` non è stato fatto. Il criterio d'uscita della tappa ("meno chiamate a `_StringRelease`", "Fibonacci sotto FPC `-O2`") resta lontano: servono la selezione delle istruzioni con operandi diretti, poi SSA e la cancellazione delle coppie retain/release.

`--mir-no-registers` resta come aiuto per isolare un errore della promozione.

## 24. Front-end: `uSemantic.pas` diviso da un programma (16 dicembre 2026)

È la mappa del §4.2, scritta come strumento rilanciabile: `tools/split-class.py` legge `uSemantic.pas` di upstream al pin corrente e una tabella di regole (`tools/split-semantic.rules`: "strato, espressione regolare sul nome del metodo"), e scrive in `target/split` le stesse righe di codice come sedici unità. Upstream non è toccato e nessun corpo di metodo è riscritto.

**Forma scelta.** Non le "classi collaboratrici con un contesto condiviso" ipotizzate nel §4.2, ma la tecnica provata lo stesso giorno su `mir.lower`: una **catena di classi**, una per unità. Il nucleo (`uSemantic.core`) tiene i 212 campi, le routine che non sono metodi e i metodi che nessuna regola nomina; ogni strato eredita dal precedente; in cima `uSemantic.pas` dichiara `TSemanticAnalyser` come ultimo anello, così il resto del compilatore non cambia. Un metodo che uno strato basso chiama in uno alto è dichiarato nel nucleo `virtual; abstract` e ridefinito dove sta. È la forma che non richiede di riscrivere i corpi; i collaboratori veri richiederebbero di cambiare ogni accesso a un campo.

**Risultato al pin `1d36ee84`** (30.192 righe, 449 metodi):

| Unità | Righe | Metodi |
|---|---|---|
| `uSemantic.core` | 5.811 | 132 |
| `uSemantic.facts` | 532 | 23 |
| `uSemantic.scope` | 1.324 | 29 |
| `uSemantic.access` | 262 | 11 |
| `uSemantic.types` | 1.652 | 34 |
| `uSemantic.consts` | 968 | 17 |
| `uSemantic.checks` | 1.434 | 38 |
| `uSemantic.xref` | 370 | 11 |
| `uSemantic.generics` | 2.533 | 30 |
| `uSemantic.overloads` | 703 | 11 |
| `uSemantic.closures` | 1.670 | 19 |
| `uSemantic.rewrite` | 818 | 12 |
| `uSemantic.stmts` | 3.300 | 15 |
| `uSemantic.exprs` | 5.272 | 38 |
| `uSemantic.decls` | 3.511 | 29 |
| `uSemantic` | 49 | 0 |

**La prova che il comportamento non cambia** (`tools/split-frontend.sh`), che è quella di upstream stesso:

1. il compilatore costruito dalle unità divise compila i sorgenti non divisi negli **stessi byte** del compilatore di upstream;
2. con `--suite`, i test di upstream costruiti sulle unità divise ed eseguiti accanto al compilatore diviso danno lo **stesso resoconto**: 6369 test, lo stesso unico fallimento dovuto all'ambiente.

Tempo dell'auto-compilazione: 21,13 s contro 21,29 s di upstream, cioè nessuna differenza misurabile, benché 123 chiamate siano diventate virtuali.

**Cosa misura, e cosa non risolve.**

- **L'intreccio è alto: 123 metodi su 449 sono chiamati dal basso verso l'alto.** La divisione in file è meccanica, quella in componenti indipendenti no: tutti gli strati vedono tutti i campi e si richiamano a vicenda. Questo numero è la misura che il §4.2 voleva.
- **I file grandi restano grandi dove i metodi sono grandi**: `AnalyseTypeDecls` è di 1.306 righe, `AnalyseFuncCallExpr` di 1.205. Dividere i metodi è un cambiamento di codice, non uno spostamento, e spetta all'autore.
- Il nucleo ha ancora 132 metodi di nomi eterogenei, che la tabella non classifica.
- I nomi degli strati e la tabella sono una mia proposta, non una struttura concordata con l'autore.
- Le unità divise si compilano solo con il compilatore di upstream (gli strati usano `uSemantic` nella sezione implementation, un ciclo che `blaise-mir` non gestisce).
- Non è stato proposto nulla a upstream. `CONTRIBUTING` chiede una discussione prima del codice e richieste sotto le 1.500 righe: questo materiale serve ad aprire quella discussione con numeri veri, non a essere inviato così.

**Seguire upstream.** Lo strumento non è una patch: a ogni spostamento del pin si rilancia. Un metodo nuovo che nessuna regola nomina finisce nel nucleo senza rompere nulla; una dichiarazione `forward` fra le routine libere, che oggi non c'è, lo farebbe fermare con un messaggio.

## 25. Le routine mai eseguite: carichi mirati (16 dicembre 2026)

L'elenco esatto, alla copertura di 2828 routine, diceva **375 mai eseguite** da auto-ricompilazione e suite del compilatore. Tre prove nuove le riducono a **197 (7,0%)**:

| Prova | Mai eseguite dopo |
|---|---|
| Auto-ricompilazione e suite dei test del compilatore | 375 |
| `tests/workloads.sh`: 33 esecuzioni del compilatore con le routine dell'IR in modi che l'auto-ricompilazione non tocca | 308 |
| Suite della libreria standard (un altro programma, le stesse routine) | 269 |
| `tests/programs/libtour.pas`: chiama le routine di libreria che nessuna suite chiama | 197 |

**`workloads.sh`** esegue il compilatore di upstream e quello con le routine dell'IR con gli stessi argomenti e pretende lo stesso risultato: ogni file scritto, i due flussi, il codice d'uscita. I carichi: gli altri cinque target (assembly e binario), compilazione incrementale a freddo e a caldo, `--static`, `--dynamic`, `--debug`, `--debug-opdf`, `--dump-ast`, `--check`, `--emit-xref`, `--emit-tokens`, `--emit-iface`, `--warn-narrowing`, assemblatore e linker esterni, sorgenti con errori di sintassi e di semantica, sorgente mancante, l'intero compilatore emesso per macOS arm64. Tutti identici; 8 finiscono in errore, lo stesso nei due compilatori.

Due differenze incontrate e spiegate, nessuna un errore dell'IR:

- con assemblatore e linker esterni il binario cambia da un'esecuzione all'altra anche con il solo compilatore di upstream: lì si confronta ciò che il programma prodotto stampa;
- i file `.bif` registrano un'impronta del binario del compilatore, che è per forza diversa: viene neutralizzata nel confronto.

**Le 197 che restano:** 52 driver, linker, unità, 35 altro, 30 front-end, 30 backend/assembler x86-64, 22 arm64, 19 libreria, 9 Mach-O. Sono percorsi rari del compilatore; un errore lì resterebbe invisibile.

**Come leggere il 93%.** Conta l'ingresso nella routine, non i suoi rami. Per le routine di libreria "eseguita" vuol dire eseguita in un altro programma (la suite della libreria o `libtour`), con lo stesso corpo generato dall'IR, non dentro il compilatore, dove sono codice collegato ma mai chiamato.

## 26. Tappa 5, secondo passo: selezione delle istruzioni (16 dicembre 2026)

Quattro cose nell'emettitore x86-64, nessuna nell'IR:

- **operandi diretti:** il secondo operando di un'operazione o di un confronto resta dov'è quando è una costante di 32 bit o un valore in un registro macchina (`addq $3, %rax`, `cmpq %r12, %rax`, `shrq $3, %rax`, `imulq $31, %rax, %rax`);
- **rax ricordato:** l'emettitore sa quale registro dell'IR `rax` contiene e non lo ricarica; ogni istruzione fuori da un elenco esplicito, e ogni inizio di blocco, azzera il ricordo;
- **confronto e salto fusi:** un confronto letto solo dal salto che lo segue decide con i flag, senza costruire il valore booleano;
- **niente salto al blocco successivo.**

| Misura | upstream | IR prima | IR ora |
|---|---|---|---|
| Auto-compilazione, CPU, minimo di 3 (cache dell'RTL a freddo) | 24,74 s | 25,66 s | 23,05 s |
| Banco aritmetico | 0,58 s | 0,78 s | 0,62 s |
| Binario del compilatore | 6,97 MB | 9,21 MB | 7,66 MB |

I tempi di auto-compilazione di questa tabella non sono confrontabili con quelli della sezione 23: qui la cache dell'RTL è cancellata prima di ogni misura.

Verifiche: `unit.sh` 77 test; `check.sh --self` (ricostruzione identica, conteggi dell'heap uguali, frame); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 27. Tappa 5, terzo passo: registri transitori, forme sul posto, letterali (16 dicembre 2026)

- **Registri transitori** (`mir.homes`): un registro letto una volta sola, dall'istruzione subito dopo quella che lo definisce e come primo operando, non riceve alcun posto: resta nel registro di lavoro. Se l'emettitore non lo trova più lì, rifiuta la routine, che resta quella di upstream: nessuna è stata rifiutata (2828 prima e dopo).
- **Forme sul posto** (emettitore): operando in memoria (`addq -24(%rbp), %rax`), operandi commutativi scambiati quando il secondo è a portata di mano, copia in una sola mossa, confronto dove il valore vive, aggiornamento sul posto (`I := I + 1` diventa `addq $1, %rbx`).
- **Soglia della promozione** abbassata: un posto usato due volte va in un registro macchina.
- **Letterali** (`mir.arc`): tolte le retain e le release il cui operando è, nello stesso blocco, un letterale stringa, che è immortale.

Provato e scartato: il test su nil prima di ogni release toglie chiamate ma non tempo, e fa crescere il binario del 3%.

| Misura | upstream | IR dopo §26 | IR ora |
|---|---|---|---|
| Auto-compilazione, CPU, minimo di 3 | 24,39 s | 23,11 s | 22,62 s |
| Binario del compilatore | 6,97 MB | 7,66 MB | 6,81 MB |
| Frame di tutte le routine | 1.290.896 byte | 1.038.608 | 1.020.992 |
| Banco aritmetico | 0,59 s | 0,62 s | 0,62 s |
| Fibonacci(42) ricorsivo | 1,22 s | 1,50 s | 1,30 s |
| Chiamate a `_StringRelease` compilando `dynarrays.pas` | 2.084.616 | 1.972.582 | 1.972.582 |
| Chiamate a `_StringAddRef`, stessa compilazione | 1.404.966 | 1.292.929 | 1.241.634 |

**Criteri d'uscita della tappa 5, allo stato dei fatti.**

- *Meno chiamate a `_StringRelease`*: sì, ma di poco (−5,4% le release, −11,6% le retain), contate con gdb su una compilazione piccola, non sull'auto-compilazione. La differenza sulle release viene dall'abbassamento, non da un'analisi: la cancellazione di coppie vere e proprie non c'è. Nell'IR del compilatore non esiste una sola coppia retain/release dello stesso valore senza una chiamata in mezzo: servono fatti sulla proprietà attraverso le chiamate.
- *Fibonacci sotto FPC `-O2`*: **no**. FPC 3.2 `-O2` fa 0,96 s, upstream 1,22 s, l'IR 1,30 s. Il codice dell'IR per `Fib` ha meno istruzioni di quello di upstream ma non è più veloce; senza un profilatore sulla macchina (manca `perf`) non so dire perché. Il ciclo aritmetico è ormai più corto di quello di upstream (9 istruzioni nel corpo) e dura uguale: lo domina la catena di dipendenze della moltiplicazione.

**Non fatto della tappa 5:** SSA, eliminazione dei controlli sui limiti, linear scan vero. La promozione attuale sceglie fino a cinque posti per peso; i posti sono già condivisi tra registri che non vivono insieme, quindi il guadagno atteso da un linear scan è nei casi con più di cinque posti caldi.

Verifiche: `unit.sh` 78 test; `check.sh --self`; `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 28. Front-end: anche il parser, e l'ordine degli strati (16 dicembre 2026)

Lo strumento della sezione 24 non è più legato a `uSemantic.pas`: `tools/split-class.py UNITÀ CLASSE PREFISSO REGOLE USCITA` divide qualunque unità fatta di una classe sola. `tools/split-frontend.sh` (prima `split-semantic.sh`) lo applica alle due unità monolitiche del front-end e prova il risultato insieme.

| Unità | Righe | Metodi | Unità generate | Metodi chiamati da uno strato più basso |
|---|---|---|---|---|
| `uSemantic.pas` | 30.192 | 449 | 16 | 93 (erano 123) |
| `uParser.pas` | 7.883 | 127 | 10 | 13 (erano 17) |

**Il parser è molto meno intrecciato della semantica**: il 10% dei metodi è chiamato dal basso, contro il 21%. Gli strati sono token, nomi, rifiuti, costanti, tipi, espressioni, istruzioni, dichiarazioni; la più grande delle unità ha 2.450 righe.

**L'ordine degli strati ora è calcolato.** `--suggest-order` cerca, spostando uno strato alla volta finché migliora, l'ordine della catena con meno metodi chiamati dal basso. Le regole lo fissano con una riga `@order`, separata dall'ordine delle righe (che decide solo quale regola incontra per prima un nome). È una ricerca locale: trova un ordine migliore, non dimostra che sia il migliore.

Prova, con entrambe le unità divise: stessi byte nell'auto-compilazione, e i 6369 test di upstream danno lo stesso resoconto (1 fallimento, lo stesso).

Restano i limiti della sezione 24: è una divisione in file, tutti gli strati vedono tutti i campi, i corpi non sono toccati. I 93 metodi della semantica sono l'elenco da cui partirebbe una divisione vera in componenti.

## 29. Tappa 3 oltre il 90%: da 2828 a 2952 routine (16 dicembre 2026)

| Passo | Routine dall'IR | Su 3135 con un corpo | Su 3194 |
|---|---|---|---|
| Inizio della giornata | 2828 | 90,2% | 88,5% |
| Globali come ricevitori, `High`/`Low`, cast a oggetto, routine esterne | 2905 | 92,7% | 91,0% |
| `Free` del risultato di una chiamata, operatore `@` | 2925 | 93,3% | 91,6% |
| Chiamate a routine annidate | 2952 | 94,2% | 92,4% |
| Routine predefinite che sono una chiamata al runtime | 2981 | 95,1% | 93,3% |
| Risultati di tipo record senza campi contati | 2994 | 95,5% | 93,7% |

Il 90% è ora superato su entrambi i totali della sezione 21.

**Cosa è stato aggiunto, e come è stato deciso.** Ogni forma è stata scritta leggendo cosa fa il backend di upstream per quella forma, non per analogia:

- **Metodo o `Free` su una variabile globale che tiene un oggetto:** il ricevitore è letto dalla globale, preso in prestito come un campo; `Free` rilascia e azzera la globale.
- **`High` e `Low` di un tipo ordinale:** costanti, con la stessa tabella di upstream (compresi sottointervalli ed enumerazioni con ordinali espliciti).
- **Cast di un intero di 64 bit a riferimento di classe** (`TObject(1)` usato come etichetta nelle liste).
- **Chiamate a routine `external`:** su questo target sono chiamate come le altre, con il nome a cui sono legate. Restano rifiutate quelle con un numero variabile di argomenti, con un record per valore (viaggerebbe secondo la convenzione C) o con un risultato contato (nessuno ne dichiara la proprietà). Era la categoria più numerosa: 66 routine.
- **`Free` del risultato di una chiamata o di un getter:** nessuna variabile da azzerare, il riferimento ricevuto viene rilasciato.
- **`@X`:** indirizzo di una locale, di un parametro `var`, di una globale, di un campo, di un elemento di array dinamico (con il controllo dei limiti, come upstream). Solo valori semplici: l'indirizzo di qualcosa di contato permetterebbe scritture che saltano il conteggio.
- **Routine annidate:** la routine esterna passa alle annidate, prima degli argomenti, gli indirizzi delle variabili che usano, nell'ordine che il front-end ha calcolato; una variabile tenuta in un registro viene spostata nel frame con lo stesso meccanismo dei parametri `var`. I corpi delle routine annidate restano quelli di upstream: nell'elenco delle routine non compaiono come voci proprie.

- **Routine predefinite:** `GetMem`, `ReallocMem`, `FreeMem`, `ZeroMem`, `CompareStr`, `CompareText`, `Abs` su interi, `UpCase`, `ParamStr`, `GetCurrentDir`, `FileAge`, `ChangeFileExt`, `ListDir`, `DeleteFile`, `WriteFile`, `AppendFile`, `Halt`. Le stringhe che il runtime restituisce nascono senza proprietario, come per upstream (`ArcExprIsUnownedStrTransient`). Due particolarità di upstream sono tenute: `Abs` su un `UInt32` lo legge con il segno (quel caso è rifiutato) e `UpCase` non rilascia una stringa creata come argomento (rifiutato anche questo).
- **Risultati di tipo record senza campi contati:** con la classificazione di upstream (`RecretClassify`, chiamata direttamente). Un record di 8 byte torna nel registro del risultato; uno più grande in un buffer del chiamante, il cui indirizzo precede `Self` e gli argomenti. In `V := F(...)` la chiamata scrive direttamente `V`, azzerata prima di valutare gli argomenti, solo se nessun argomento può leggerla: il predicato è quello di upstream (`CallAliasesDestVar`: ogni argomento che non sia un letterale o il nome di un'altra variabile conta come possibile lettura). Negli altri casi il risultato arriva in un blocco del frame e viene copiato. Restano rifiutate le classi a due registri e in virgola mobile, che nel compilatore non compaiono.

**Programmi di prova nuovi**, tutti nel ciclo di `check.sh` (uscita e conteggi dell'heap uguali a upstream): `globals2`, `externals`, `frees2`, `addresses`, `nested`, `builtins2`, `recresults`.

**Cosa resta (200 routine, di cui 59 senza corpo):** risultati di tipo record con campi contati (27), record per valore con campi contati (25) e record locali con campi contati (7), che hanno lo stesso prerequisito (copia e rilascio campo per campo, e una forma nuova nella tabella di unwind); virgola mobile (circa 20); array statici locali; parametri di tipo procedura; interfacce come valori.

## 30. Record con campi contati: da 2994 a 3049 routine (16 dicembre 2026)

Era il prerequisito comune a tre categorie di rifiuti: risultati di tipo record con campi contati (27 routine), parametri per valore (25), locali (7).

**Disegno.** Upstream descrive un record del frame nella tabella di unwind con una voce di tipo "aggregato" che punta a una routine di rilascio generata per quel tipo. Qui non serve: un record del frame è descritto **campo per campo**, ogni stringa, oggetto o array dinamico come una voce normale all'offset in cui si trova. Il runtime rilascia le stesse cose, e non c'è nulla da aggiungere alla tabella dei puntatori di upstream. Nell'IR uno slot può dichiarare `fields string 0 class 8`; l'emettitore azzera quelle parole nel prologo e scrive le voci, il verificatore controlla che stiano nello slot.

**Regole, lette dall'assembly di upstream e riprodotte:**

- **Locale:** azzerato all'ingresso; all'uscita si rilascia ogni campo, nell'ordine dei campi.
- **Parametro per valore:** la routine lavora su una copia; dopo la copia prende un riferimento in più a ogni campo e li rilascia all'uscita. Un parametro `const` è il record del chiamante, preso in prestito.
- **Copia intera `A := B`:** un riferimento in più a ciò che tiene `B`, uno in meno a ciò che teneva `A`, poi i byte.
- **Risultato:** sempre nel buffer del chiamante, che ne resta il proprietario (la routine chiamata non lo dichiara nella propria tabella). In `V := F(...)` senza argomenti che possano leggere `V`, il chiamante rilascia i campi di `V`, la azzera e passa il suo indirizzo. Altrimenti, e quando la destinazione è un campo, il risultato arriva in un blocco del frame e i suoi byte, riferimenti compresi, passano alla destinazione.
- **Risultato usato come valore** (`Join(Make(a, b))`, `Make(a, b).Name`): un blocco del frame che l'istruzione rilascia e azzera quando finisce; la routine lo fa all'uscita per le istruzioni interrotte da un'eccezione gestita altrove.

**Un difetto di upstream, lasciato a upstream.** Un `Break`, `Continue`, `Exit` o `raise` che esce da un'istruzione che tiene ancora un record restituito da una chiamata (tipicamente nella condizione di un `if`) non lo rilascia mai: upstream perde un blocco a ogni passaggio. Misurato con `heapcount.sh` su quattro programmi minimi. Riprodurre la perdita non avrebbe senso e comportarsi meglio violerebbe la regola del comportamento identico, quindi quelle routine restano di upstream (`Skips` in `mrecords.pas` lo documenta: perde un blocco in entrambe le build). È un candidato per una segnalazione a upstream.

**Non coperto:** record annidati o array di dimensione fissa con contenuto contato, campi interfaccia, deboli o closure.

**Verifica:** `mrecords.pas` (locali, parametri, copie, risultati in variabili, campi, globali e parametri `var`, eccezioni attraverso i frame, uso come valore in cicli) con uscita e conteggi dell'heap uguali a upstream; due test unitari sugli slot di record.

## 31. Cast, `is`, `Free` e byte tramite puntatore: da 3049 a 3072 routine (16 dicembre 2026)

Quattro rifiuti piccoli, ciascuno risolto leggendo cosa fa upstream:

- **Cast di un oggetto restituito da una chiamata** (`TFoo(Lista.Get(I))`): è lo stesso oggetto con il riferimento che la chiamata ha consegnato, ma upstream lo vede così solo quando il cast è scritto con il nome della classe stessa (`ArcExprOwnsRef`); con un altro nome non lo rilascia mai, e quel caso resta rifiutato.
- **`is` su un oggetto restituito da una chiamata:** il riferimento viene rilasciato dopo il test, come fa upstream.
- **`Free` su un elemento di array dinamico di oggetti** (rilascio e azzeramento all'indirizzo dell'elemento, con il controllo dell'indice) **e sul risultato di una proprietà indicizzata** (il riferimento consegnato dal getter).
- **`P[K] := Chr(N)` e `P[K] := 'x'` tramite `PChar`:** il byte è scritto direttamente, senza creare una stringa.

Programma di prova: `casts2.pas`.

| | Routine dall'IR | Su 3135 con un corpo | Su 3194 |
|---|---|---|---|
| Dopo i record con campi contati | 3049 | 97,3% | 95,5% |
| Dopo questa sezione | 3072 | 98,0% | 96,2% |

**Cosa resta (122 routine, di cui 59 senza corpo):** virgola mobile (circa 15), parametri e locali di tipo procedura (circa 15), puntatori a valori contati (11), interfacce (5), array aperti (5), `for in` (2), più casi singoli.

## 32. Tappa 5, quarto passo: analisi di vita, registri che una chiamata non conserva, uscita rapida (16 dicembre 2026)

Nuova unità `mir.live`: per i registri che non sono locali a un blocco (parametri, variabili, valori che escono dal blocco; fino a 64 per routine, un bit ciascuno) calcola con le equazioni all'indietro quali sono vivi dove. Una routine con un `try` è lasciata com'era: i percorsi delle eccezioni non sono nei terminatori dei blocchi.

Su questa analisi poggiano quattro cose:

- **Copie morte** (`MirDropDeadCopies`): la copia in un registro che nessun percorso legge prima di riscriverlo è tolta. È lo zero con cui partono `Result` e le variabili quando ogni percorso le assegna.
- **Registri che una chiamata non conserva** (`mir.homes`): un posto che non tiene un valore attraverso una chiamata vive in `r10` o `r11`, senza nulla da salvare e ripristinare. I posti condivisi dei valori di un solo blocco sono ora due gruppi, quelli che attraversano una chiamata e quelli che no.
- **`lea`** (emettitore): registro macchina più o meno costante in un'istruzione sola; se il risultato lo legge solo l'istruzione dopo, è calcolato direttamente dove quella lo vuole (il registro di un argomento, il posto di una variabile).
- **Uscita rapida senza frame** (emettitore): se la routine comincia confrontando un argomento con un argomento o una costante e, da un lato, restituisce un argomento o una costante passando solo per copie e salti, quel lato è emesso prima del prologo: confronto, salto, valore, `ret`. Il resto della routine segue intero. Non è applicata quando si generano le righe per il debugger. Nel compilatore la prendono **21 routine**: è una forma rara, e va detto che l'ho cercata guardando Fibonacci.

| Misura | upstream | IR al §27 | IR ora |
|---|---|---|---|
| Auto-compilazione, CPU, minimo di 3 | 22,50 s | 22,62 s | 18,72 s |
| Binario del compilatore | 6,97 MB | 6,81 MB | 6,71 MB |
| Frame di tutte le routine | 1.275.424 byte | 1.020.992 | 972.272 |
| Banco aritmetico | 0,58 s | 0,62 s | 0,56 s |
| Fibonacci(42) ricorsivo | 1,23 s | 1,30 s | 0,89 s |

Le colonne non sono del tutto confrontabili: tra il §27 e ora sono passate dall'IR altre 244 routine (2828 → 3072), e la macchina oggi misura upstream a 22,5 s dove allora misurava 24,4. Il confronto pulito è tra le due colonne di oggi: **−17% di tempo nell'auto-compilazione** rispetto a upstream.

**Criteri d'uscita della tappa 5.**

- *Fibonacci sotto FPC `-O2`*: **sì, di poco**: 0,89 s contro 0,96 s (FPC 3.2). Il margine viene quasi tutto dall'uscita rapida: metà delle chiamate di Fibonacci sono casi base.
- *Meno chiamate a `_StringRelease`*: invariato dal §27 (−5,4%), non c'è stato lavoro su questo.

**Ancora non fatto della tappa 5:** SSA, eliminazione dei controlli sui limiti, cancellazione di coppie retain/release attraverso le chiamate, linear scan vero.

Verifiche: `unit.sh` 83 test (tre nuovi: registri attraverso una chiamata, copia morta, uscita rapida); `check.sh --self` (36 programmi, auto-ricompilazione identica, 3072 routine); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 33. Correzione: il totale «3135 routine con un corpo» era sbagliato (16 dicembre 2026)

La sezione 21 diceva che 59 delle routine rimaste a upstream erano dichiarazioni esterne senza corpo, e da lì in poi ho riportato due totali, 3194 e 3135. **È falso, e l'errore è mio.** Il driver salta le dichiarazioni senza corpo prima di contarle (`if ADecl.Body = nil then Exit`): tutte le 3194 routine contate hanno un corpo. Le 59 erano routine con un corpo rifiutate con il messaggio «external routine X», dove X è la routine esterna che *chiamavano*; ho letto il nome dopo i due punti come se fosse la routine rifiutata. Verificato oggi: nessuna dichiarazione `external` compare nel resoconto, né tra le coperte né tra le rimaste, e dalla sezione 29 quelle chiamate passano dall'IR.

Conseguenze:

- **Il totale è uno solo: 3194.** Le percentuali «su 3135» delle sezioni 21, 22, 29, 30 e 31 sono gonfiate di circa due punti. Le righe «Su 3194» delle stesse tabelle sono giuste.
- **Il traguardo della tappa 3 (90%) è 2875 routine, non 2822.** La sezione 22 lo dava per raggiunto a 2828 (che è l'88,5%): non lo era. È stato raggiunto davvero nella sezione 29, a 2925.
- Le frasi «di cui 59 senza corpo» nelle sezioni 29 e 31 vanno lette senza quell'inciso: le routine rimaste avevano tutte un corpo, quindi l'IR poteva arrivare a coprirle. Lo stesso vale per il messaggio del commit `bb25a00`, che riporta «98,0% delle 3135 con un corpo»: il numero giusto è il 96,2% di 3194.

| Sezione | Routine dall'IR | Percentuale dichiarata (su 3135) | Percentuale vera (su 3194) |
|---|---|---|---|
| 22 | 2828 | 90,2% | 88,5% |
| 29 | 2994 | 95,5% | 93,7% |
| 30 | 3049 | 97,3% | 95,5% |
| 31 | 3072 | 98,0% | 96,2% |

## 34. Valori di tipo procedura e puntatori a valori contati: da 3072 a 3102 routine (16 dicembre 2026)

- **Indirizzo di una routine** (`TCompare = function(...)`): parametri, locali e variabili di modulo di questo tipo sono un puntatore; la chiamata tramite la variabile valuta gli argomenti come una chiamata diretta e legge l'indirizzo dopo, come upstream; `@Routine` è il simbolo; il cast fra puntatore e tipo procedura è la stessa parola.
- **Puntatore a metodo** (`procedure(...) of object`): due parole, indirizzo e oggetto. Il parametro arriva come indirizzo del blocco del chiamante e la routine ne fa una copia; `@Oggetto.Metodo` costruisce il blocco nel frame (dal vtable se il metodo è virtuale), con l'oggetto in prestito; la chiamata prende un riferimento all'oggetto dopo gli argomenti e lo rilascia al ritorno, come upstream. Restano rifiutati: variabili locali e di modulo di questo tipo, parametri oltre il sesto registro, `reference to`.
- **Stringhe, oggetti e array tramite puntatore tipizzato** (`S^` con `S: ^string`): la lettura è in prestito, la scrittura è quella di un campo (il posto prende un riferimento, salvo che il valore sia già posseduto, e rilascia quello che aveva). Così passano dall'IR gli interni di `TStringList`.
- **Scritture di proprietà e chiamate riscritte dalla semantica**: dove upstream emette la chiamata che la semantica ha messo al posto dell'istruzione (`LoweredSetterCall`, `LoweredCallStmt`), l'abbassamento fa lo stesso.

Programmi di prova: `procvals.pas`, `ptrmanaged.pas`.

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 31 | 3072 | 96,2% |
| Dopo questa sezione | 3102 | 97,1% |

**Cosa resta (92 routine, tutte con un corpo):** virgola mobile (15), built-in non ancora coperti (circa 12), interfacce (8), array statici locali (5), array aperti (5), `SetLength` di array di record (5), indice di array che può chiamare (5), variabili per thread (5), campi `weak` (3), e casi singoli.

Verifiche: `unit.sh` 83 test; `check.sh --self` (38 programmi, auto-ricompilazione identica); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 35. Built-in rimasti, ordine tra stringhe, array statici locali: da 3102 a 3117 routine (16 dicembre 2026)

- **Built-in**: `ProcessCreate`, `ProcessSetExe`, `ProcessAddArg`, `ProcessExecute`, `ProcessWaitOnExit`, `ProcessFree`, `ProcessRunning`, `ProcessExitCode`, `ProcessReadOutput`, `ParamCount`, `RenameFile`, `ForceDirectories`, `Assigned` (su un valore non restituito da una chiamata), `string(PChar)`.
- **Ordine tra stringhe** (`<`, `>`, `<=`, `>=`): `_StringCompare` e il confronto con zero del suo risultato a 32 bit, come upstream.
- **Funzione built-in usata come istruzione** (`ForceDirectories(...)` senza usare il risultato), quando il risultato non è un valore contato.
- **Array statici locali di valori semplici** (`Buf: array[0..19] of Byte`): un blocco del frame azzerato all'ingresso, come upstream; lettura, scrittura e `@Buf[I]` con il controllo dei limiti che la semantica ha già messo. Restano rifiutati gli array statici locali di stringhe, oggetti o record.

Programmi di prova: `builtins3.pas`, `localarrays.pas`.

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 34 | 3102 | 97,1% |
| Dopo questa sezione | 3117 | 97,6% |

Verifiche: `unit.sh` 83 test; `check.sh --self` (40 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 36. Campi weak, array di record, variabili per thread, indici «quieti»: da 3117 a 3133 routine (16 dicembre 2026)

- **Campi `[weak]`**: la lettura è quella di un campo normale (upstream genera lo stesso codice); la scrittura passa da `_WeakAssign`, che registra il posto senza prendere un riferimento; un valore restituito da una chiamata viene rilasciato dopo, come upstream.
- **`SetLength` su array di record con campi contati**: serve la routine `__DynElems_<n>` che upstream genera per quel tipo. Il numero dipende dall'ordine interno del suo backend, quindi non si può calcolare: l'ambiente lo legge dal corpo che upstream ha prodotto per la stessa routine, e risponde solo se ce n'è uno solo.
- **Variabili per thread** (`threadvar`) di valori semplici: nuova istruzione IR `tlsaddr @Simbolo`, emessa come `movq %fs:0` più `leaq Simbolo@tpoff`. Quelle che contengono valori contati restano a upstream (le «arma» per la fine del thread). Lo splicer ora distingue le etichette in `.tbss`/`.tdata`: una variabile per thread non viene mai più scambiata per una globale.
- **Indice che upstream considera «con chiamata»** ma che non può modificare l'array (`Length`, `Ord`, `High`, `Low`, `SizeOf`, conversioni fra interi, controllo di un altro indice): upstream legge l'array prima dell'indice e l'IR dopo, differenza osservabile solo se l'indice sostituisse l'array.
- **Scrittura di un elemento di un array di modulo.**

Programmi di prova: `weakrec.pas`, `quietindex.pas`, `threadvars.pas` (con due thread). Test unitari: 85.

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 35 | 3117 | 97,6% |
| Dopo questa sezione | 3133 | 98,1% |

**Restano 61 routine**: virgola mobile (16), interfacce (8), array aperti (5), closure (3), e casi singoli.

Verifiche: `unit.sh` 85 test; `check.sh --self` (43 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 37. Virgola mobile a 64 bit: da 3133 a 3141 routine (16 dicembre 2026)

**Scelta di progetto.** Un `Float64` vive dove vivrebbe un intero, come sequenza di bit: in un registro generale o in una cella del frame. Passa da `%xmm0`/`%xmm1` solo per la durata di un'operazione, e dai registri `%xmm` della convenzione quando è argomento o risultato. Così l'analisi di vita, l'assegnazione dei registri e le copie restano quelle degli interi, senza una seconda classe di registri. Costa un `movq` in più per operando; il compilatore usa i float pochissimo, quindi qui conta la copertura, non la velocità.

**IR.** Due istruzioni nuove: `fconst f64 <testo>` (il numero come lo legge l'assemblatore: upstream passa il testo del letterale a `.double`, e lo stesso testo dà gli stessi bit) e `fpround` (arrotondamento al più vicino con i pari, `cvtsd2si`; `fptosi` tronca). `fadd`/`fsub`/`fmul`/`fdiv`, `fcmp`, `sitofp` c'erano già nell'IR ma l'emettitore non le conosceva.

**Uguale a upstream, verificato leggendone il codice:**

- confronti secondo IEEE 754: con un NaN tutto è falso tranne `<>`; `<` e `<=` sono chiesti come `>` e `>=` a lati scambiati, `=` richiede anche il flag di parità spento;
- negazione girando il bit del segno (quindi `-0.0` e il segno di un NaN), non con `0 - x`;
- un intero dove serve un float è convertito con `cvtsi2sdq`; un letterale intero è il numero `N.0`;
- `mod` fra float è `_BlaiseFMod`; `Trunc` tronca, `Round` usa il modo di arrotondamento del processore;
- argomenti: ogni specie conta i suoi registri (interi `%rdi`…, float `%xmm0`…).

**Non coperto, resta a upstream:** `Float32`; float passati sullo stack (più di 8, o con più di 6 interi); `Abs`, `Sqrt` e gli altri built-in matematici; `Format` e `Write` con float; conversione da interi senza segno a 32 e 64 bit.

Programma di prova: `floats.pas` (bit esatti dei risultati, NaN, infinito, `-0.0`, otto float e sei interi nella stessa chiamata, campi, record, array). Test unitari: 88.

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 36 | 3133 | 98,1% |
| Dopo questa sezione | 3141 | 98,3% |

**Un test instabile corretto.** `builtins3.pas` leggeva l'uscita di un processo figlio mentre girava: i pezzi letti, e quindi i blocchi allocati, dipendevano dal tempismo (una volta 41 contro 40, nella build di *upstream*). Ora aspetta la fine del figlio e poi legge: 40 esecuzioni su 40 uguali.

Verifiche: `unit.sh` 88 test; `check.sh --self` (44 programmi, auto-ricompilazione identica); `suite.sh` (1210 e 6369 test, stesso resoconto: la libreria standard esercita i float nella formattazione e nella matematica); `workloads.sh` (33 esecuzioni identiche).

## 38. Retain e release di `nil` senza chiamata (16 dicembre 2026)

Le routine del runtime (`_StringRelease`, `_ClassRelease`, `_StringAddRef`…) tornano subito quando ricevono `nil`. L'emettitore ora fa quel controllo sul posto (`testq %rdi, %rdi` / `je` oltre la chiamata) quando l'operando è un registro dell'IR: il comportamento è lo stesso, la chiamata a vuoto non parte. Nessuna routine in più dall'IR: restano 3141 su 3194 (98,3%).

**Misura** (il compilatore costruito dall'IR che compila `dynarrays.pas`, chiamate contate con un breakpoint di gdb):

| Routine del runtime | Prima | Dopo |
|---|---|---|
| `_StringRelease` | 2 161 092 | 1 579 853 (−27%) |
| `_ClassRelease` | 5 944 533 | 5 508 678 (−7%) |
| `_ClassAddRef` | 2 950 117 | 2 943 816 |

Il tempo di auto-compilazione **non cambia in modo misurabile** (17,4 s prima, fra 17,2 e 18,6 s dopo, tre esecuzioni ciascuno): la chiamata risparmiata era già un ritorno immediato. L'uscita dell'auto-compilazione è identica byte per byte.

**Cancellazione delle coppie retain/release: non rende.** Sull'IR dell'intero compilatore (15 329 retain, 28 608 release) le coppie sullo stesso registro nello stesso blocco sono 32, tutte con una chiamata in mezzo. I retain seguono quasi sempre una chiamata (10 265) o una lettura (2 988); i release seguono una lettura (28 247). Per toglierne servirebbe un'analisi di proprietà fra blocchi e attraverso le chiamate, non una pulizia locale.

**Un falso allarme da ricordare.** Sotto gdb 18.1 il compilatore (a due thread) andava in `SIGSEGV` a caso con un breakpoint su `_ClassRelease` o `_ClassAddRef`, anche nella build precedente a questa modifica e una volta in quella di upstream; fuori da gdb, 60 esecuzioni su 60 corrette. Con `set displaced-stepping off` non succede più: è il debugger, non il codice generato.

Test unitari: 89 (`TestReleaseOfNilMakesNoCall`).

Verifiche: `unit.sh` 89 test; `check.sh --self` (44 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 39. Altri built-in: da 3141 a 3145 routine (16 dicembre 2026)

- `GetProcessID`: chiamata a `_GetProcessID`, risultato a 32 bit esteso, come `ParamCount`.
- `Abs` di un `Float64`: `_BlaiseFabs`, come upstream (l'`Abs` sugli interi c'era già).
- `StrToDouble`: `_StrToDouble` con il risultato in `%xmm0`; una stringa costruita per la chiamata è rilasciata dopo, come upstream.
- `RemoveDir`: `_RemoveDir`, stessa forma di `DeleteFile`.

Routine recuperate: `TryStrToFloat`, `ConstFloatMod`, `BinDirCacheWritable`, `TBackendDriver.EnsureRTLObjects`.

Programma di prova: `builtins4.pas` (stessa uscita e stessi blocchi allocati e liberati: 431 e 429 in entrambe le build).

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 37 | 3141 | 98,3% |
| Dopo questa sezione | 3145 | 98,5% |

**Restano 49 routine**, quasi tutte casi singoli. I gruppi: indice di array che chiama davvero (4), interfacce `ICodeGen`/`IContainerWriter`/`IReaderFrom` (8), array aperti (5), indirizzo di qualcosa che non è una variabile semplice (3), `Format` con argomenti float (2), `for … in` (2), `Float32` (2), closure (3), `UpCase` del risultato di una chiamata (2, dove upstream perde un riferimento: resta a upstream apposta). Non capito: `Pointer(Sentinel)` in `_LeakTrackerEnable` è rifiutato, mentre la stessa forma in un programma di prova passa.

Gli array aperti toccano una quarantina di punti del backend di upstream (passaggio, `High`, iterazione, inoltro): per 5 routine è il gruppo con il rapporto peggiore fra lavoro e risultato.

Verifiche: `unit.sh` 89 test; `check.sh --self` (45 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (1210 e 6369 test, stesso resoconto); `workloads.sh` (33 esecuzioni identiche).

## 40. Stato della tappa 5 dopo le sezioni 38 e 39 (16 dicembre 2026)

I due criteri d'uscita sono soddisfatti: Fibonacci sotto FPC `-O2` (§32) e meno chiamate a `_StringRelease` (−27%, §38).

Restano come miglioramenti facoltativi, non come criteri: SSA, linear scan vero, cancellazione delle coppie retain/release (misurata al §38: non rende senza un'analisi fra blocchi) ed eliminazione dei controlli sui limiti. Di questi ultimi l'IR dell'intero compilatore ne contiene 834 (chiamate a `_Raise_RangeError`), ognuno fatto di due confronti e due salti; per toglierne uno bisogna dimostrare che l'indice sta sotto la lunghezza, cioè legare il limite del ciclo alla lunghezza letta: senza SSA è un'analisi delicata, e non è stata iniziata.

Le tappe che restano hanno ciascuna un ostacolo esterno: la 4 (arm64) richiede un emulatore su questa macchina, la 6 (emissione binaria diretta) un'API dell'assembler che upstream non espone.

## 41. Dove va il tempo: l'analisi che mancava alla tappa 5 (16 dicembre 2026)

Prima di scrivere altre ottimizzazioni ho misurato dove il compilatore costruito dall'IR passa il tempo mentre compila se stesso. Qui non c'è `perf`: il campionamento è fatto con gdb, fermando il processo con un segnale ogni 12 ms e leggendo dove si trova (4328 campioni su otto esecuzioni; conta il thread che riceve il segnale, quindi le percentuali sono indicative, non esatte).

| Dove | Campioni | Quota |
|---|---|---|
| `memcpy` | 846 | 19,5% |
| `_StringEquals` | 485 | 11,2% |
| `memset` | 454 | 10,5% |
| Contatori di riferimenti (`_AtomicAddInt32`/`SubInt32`, `_StringRelease`, `_StringAddRef`, `_ClassAddRef`, `_ClassRelease`) | 559 | 12,9% |
| `StrLen` | 172 | 4,0% |
| `_OrdAt` | 166 | 3,8% |
| Allocatore (`SmallGetMem`, `SmallFreeMem`, `StrAlloc`, `DrainRemoteFrees`) | 276 | 6,4% |

**Copie e azzeramenti (30%).** Vengono quasi tutti dall'assembler interno di upstream (`DoAssemble`, `EncodeInstruction`, `ParseLine`): il record `TParsedLine` contiene tre `TOperand` e viene copiato e azzerato per ogni riga di assembly. Sono copie scritte nel sorgente, non un difetto del codice generato: l'IR non può toglierle senza cambiare il comportamento. È materia per una segnalazione a upstream, non per questo progetto.

**Contatori di riferimenti (13%).** Dei 276 campioni dentro le operazioni atomiche, 128 (il 46%) sono il retain di `TList<T>.Get` su due sole liste, e altri 25 il release corrispondente in `TLinker.FindSymbol`: il ciclo che cerca un simbolo scorrendo una lista. `Get` restituisce l'oggetto con un riferimento in più, come vuole la convenzione di chiamata, e il chiamante lo rilascia subito dopo. Per cancellare quella coppia bisogna prima espandere `Get` nel chiamante (inlining) e poi dimostrare che fra retain e release nulla può liberare l'oggetto. Guadagno massimo: circa il 4% del tempo, cioè meno del rumore delle misure (±5% fra un'esecuzione e l'altra).

**Parametri oggetto.** L'altra coppia eliminabile è il retain all'ingresso e il release all'uscita di un parametro passato per valore. È sicura solo nelle routine che non chiamano nulla: sono 67 su 1391 che hanno quel retain (75 coppie su 1857), e nei campioni non compaiono fra i chiamanti che pesano.

**Controlli sui limiti: zero.** Una build di prova che non emette nessun controllo (non valida, serve solo da tetto) compila il compilatore negli stessi tempi: 16,7–18,6 s contro 16,7–18,4 s, uscita identica. Eliminarli con un'analisi non può dare più di così.

**Conclusione.** Nessuna delle ottimizzazioni rimaste della tappa 5 (SSA, linear scan, coppie retain/release, controlli sui limiti) può spostare il tempo di questo carico in modo misurabile: il tempo sta nel codice del runtime e nelle copie di record dell'assembler, che l'IR riproduce ma non decide. La tappa 5 si chiude qui. Ciò che invece rende è portare all'IR le routine calde ancora di upstream: `DoAssemble`, la più pesante, è una delle otto ferme per le interfacce.

## 42. Interfacce: da 3145 a 3150 routine (16 dicembre 2026)

Un valore di tipo interfaccia è fatto di due parole: l'oggetto e la tabella dei metodi con cui la sua classe risponde all'interfaccia (`itab_<Classe>_<Interfaccia>`). Il lowering ora copre le forme che servono al compilatore:

- **Parametro per valore**: le due parole arrivano in due registri consecutivi; la routine le tiene in un blocco di 16 byte del frame, prende un riferimento all'oggetto all'ingresso e lo rilascia all'uscita, come upstream. Il blocco è dichiarato come un record con un campo contato, così l'uscita e lo svolgimento di un'eccezione lo rilasciano senza codice apposito.
- **Variabile locale**: stesso blocco, azzerato all'ingresso.
- **Chiamata di un metodo**: gli argomenti prima, poi le due parole; l'indirizzo è letto dalla tabella alla posizione del metodo nell'interfaccia e l'oggetto va come `Self`. Una locale o un parametro per valore tiene vivo l'oggetto da sé, quindi non serve un riferimento in più (è la regola `RecvNameIsHeld` di upstream).
- **Assegnazione di un oggetto**: la prima parola come una variabile di classe (retain del nuovo, release del vecchio), la seconda con l'indirizzo della tabella. Il nome della tabella non è ricostruito: è letto dal corpo che upstream ha generato per la stessa routine, e se lì ce n'è più d'una la routine resta a upstream.
- **`nil`**: assegnazione (release, due zeri) e confronto (sulla prima parola).
- **Argomento**: le due parole di una variabile della routine, prestate; il chiamato prende il suo riferimento.
- **Risultato**: il chiamante passa per primo il puntatore a due parole azzerate, il chiamato ci scrive. `V := F()` usa due parole del frame che il frame non possiede (se la chiamata solleva restano come le lascia upstream), poi la variabile rilascia ciò che aveva e le prende.

Restano a upstream: parametri `const`/`var` di tipo interfaccia, ricevitori che sono campi o globali, risultati di tipo interfaccia usati fuori da un'assegnazione, conversione di un oggetto in interfaccia nel passare un argomento, copia fra due variabili interfaccia, `Supports`.

Routine recuperate: `RegisterDepInits`, `TCompileWorker.CompileUnit`, `TBackendDriver.CreateUnitCodeGen`, `TNativeBackendDriver.CreateCodeGen` e `CreateUnitCodeGen`. `DoAssemble` e `HandleDirective` non sono più fermate dalle interfacce ma da altro (il record `TParsedLine` con record annidati, una locale `Float32`).

Programma di prova: `intfs.pas` (stessa uscita; 1006 blocchi allocati e 1004 liberati in entrambe le build, compreso il caso in cui un'eccezione attraversa una routine con una locale interfaccia).

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 39 | 3145 | 98,5% |
| Dopo questa sezione | 3150 | 98,6% |

Verifiche: `unit.sh` 90 test; `check.sh --self` (46 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

## 43. Record annidati, array di record di più tipi, `DoAssemble`: da 3150 a 3154 routine (16 dicembre 2026)

- **Record con record dentro.** I campi contati di un record annidato sono elencati dove stanno, sommando gli scostamenti, nell'ordine in cui li percorre upstream (`EmitRecordFieldReleases` scende nei campi di tipo record). Copie, parametri per valore, risultati e svolgimento di un'eccezione usano già quell'elenco, quindi non è servito altro.
- **`SetLength` su array di record di tipi diversi nella stessa routine.** La routine di supporto `__DynElems_<n>` è numerata da upstream e prima era letta dal corpo solo se ce n'era una. Ora, quando ce n'è più d'una, è riconosciuta da quello che fa: dimensione dell'elemento e posti che rilascia (letti dalla metà della routine che rilascia). Due routine con la stessa forma fanno la stessa cosa, quindi la scelta è sicura; un corpo che non si legge per intero non viene riconosciuto e la routine resta a upstream.
- **Chiamata tramite interfaccia con più di sei argomenti**: tolto il limite, l'emettitore li mette già sullo stack.

Routine recuperate: `ParseLine`, `ResolveToolchain`, `TArm64Assembler.Assemble`, `DoAssemble`.

Programmi di prova: `nestedrec.pas` (1418 blocchi allocati, 1416 liberati in entrambe le build, compreso il caso con eccezione), `recarrays.pas` (5226 e 5224), `intfs.pas` esteso con il metodo a sette argomenti (1008 e 1006).

| | Routine dall'IR | Su 3194 |
|---|---|---|
| Dopo la sezione 42 | 3150 | 98,6% |
| Dopo questa sezione | 3154 | 98,7% |

**Tempo.** `DoAssemble` e `ParseLine` sono sul percorso caldo, ma portarle all'IR non sposta il tempo di auto-compilazione: cinque esecuzioni alternate, mediana 17,56 s con il compilatore della sezione 41 e 17,28 s con questo (differenza dentro il rumore). È quanto previsto dalla sezione 41: lì il tempo è speso in copie e azzeramenti di `TParsedLine` scritti nel sorgente, che l'IR rifà uguali. Nella stessa misura il binario di upstream `upstream/compiler/target/blaise` impiega 22,0 s.

**Confronto con upstream, rifatto con binari costruiti allo stesso modo.** Il confronto sopra usava il binario di upstream già presente, costruito altrove. Rifatto con due binari prodotti dallo stesso sorgente e dallo stesso comando di `blaise-mir`, uno senza `--mir` (codice di upstream) e uno con (3163 routine dall'IR), cinque giri alternati di auto-compilazione su una macchina in quel momento rumorosa: 26,6 / 24,5 / 24,6 / 22,2 / 22,1 s senza IR contro 20,6 / 18,8 / 18,5 / 17,5 / 17,6 s con l'IR. In ogni giro l'IR è più rapido del 20–25%. Le frasi «il tempo non cambia» delle sezioni 38, 41 e qui sopra confrontano due compilatori costruiti dall'IR fra loro, non l'IR con upstream. È una misura di tempo d'orologio su una sola macchina e un solo carico: prima di citarla fuori da qui va ripetuta a macchina ferma.

Verifiche: `unit.sh` 90 test; `check.sh --self` (48 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

**Restano 40 routine**: array aperti (5), indice di array che chiama (4), indirizzo di qualcosa che non è una variabile semplice (4), `Format` con float (2), `for … in` (2), `Float32` (3), closure (3), `UpCase` del risultato di una chiamata (2, lasciate apposta), esterne con risultato contato (2, lasciate apposta), `Supports` (1) e casi singoli.

## 44. `for … in` sui byte di una stringa: da 3154 a 3156 routine (16 dicembre 2026)

`for B in S do` con `S` stringa. La stringa è letta una volta e tenuta in una variabile che il passo semantico aggiunge alla routine (`__ficoll_<n>`), così il corpo può cambiare `S`; l'indice è un'altra variabile aggiunta. A ogni giro: lunghezza (zero per la stringa vuota, che è `nil`), confronto, byte all'indice. Alla fine del ciclo la variabile rilascia la stringa e torna a `nil`; l'uscita della routine lo fa per un ciclo lasciato da `Exit` o da un'eccezione, come upstream. Coperto solo il caso in cui la collezione è una variabile; le altre forme di `for … in` (array, insiemi, enumeratori, punti di codice) restano a upstream.

Routine recuperate: `ContentHashFnv1a64`, `TOPDFEmitter.FNV1a32`.

Programma di prova: `forinstr.pas` (corpo che cambia la stringa, `Break`, `Continue`, `Exit`, eccezione; 485 blocchi allocati e 483 liberati in entrambe le build).

Verifiche: `unit.sh` 90 test; `check.sh --self` (49 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

**Restano 38 routine** (98,8% dall'IR).

## 45. Casi singoli, primo gruppo: da 3156 a 3168 routine (16 dicembre 2026)

- **`UpCase` del risultato di una chiamata.** Upstream passa la stringa a `_OrdAt` e non la rilascia più: il riferimento si perde. L'IR fa lo stesso, per scelta, così le due build liberano gli stessi blocchi (`TLexer.DirectiveName`, `DirectiveArg`).
- **Stringa restituita da una routine esterna.** Upstream la tratta come quella di una routine del programma: arriva con un riferimento che è del chiamante e viene memorizzata senza prenderne un altro. Accettate solo le stringhe (`RawDoubleToStr`, `ReadLinkTarget`).
- **`@Rec`** di un record senza campi contati che la routine tiene nel frame (`EventNowNs`, `TEvent.WaitFor`) e **`@Obj.Arr[I]`** di un elemento di un array che è un campo (`TByteBuf.AppendBuf`).
- **Indice di array che esegue codice.** In lettura l'indice viene prima e l'array è raggiunto dopo, come in upstream: il codice dell'indice può aver sostituito l'array. In scrittura l'ordine era già quello di upstream (array fisso: valore, indice, posto; dinamico: indice e controllo, valore, posto riletto e ricontrollato), quindi è bastato togliere il rifiuto (`RegisterDriver`, `TPeLinker.SymbolRva`, `DefinedRva`, `TMachOObjectWriter.Finish`).
- **`Free` di un elemento di un array fisso** o di un array che è un campo: rilascio e azzeramento all'indirizzo dell'elemento (`TPeLinker.Destroy`).

Programmi di prova: `tail1.pas` (299 blocchi allocati e 276 liberati in entrambe le build: la differenza è la perdita di `UpCase`, riprodotta) e `callindex.pas` (189 e 187; comprende l'indice che sostituisce l'array e l'indice fuori dai limiti).

Verifiche: `unit.sh` 90 test; `check.sh --self` (51 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

**Restano 26 routine** (99,2% dall'IR).

## 46. Casi singoli, secondo gruppo: da 3168 a 3178 routine (16 dicembre 2026)

- **Puntatori a metodo (`procedure of object`) in un campo o in una locale.** Sono due parole, routine e oggetto, e l'oggetto è in prestito. Assegnazione di `nil` (due zeri), di `@Obj.Metodo` (oggetto e routine, quest'ultima letta dalla tabella virtuale se il metodo è virtuale), di un'altra variabile (copia delle due parole); `Assigned` guarda la prima parola; la chiamata attraverso un campo di `Self` prende un riferimento all'oggetto dopo gli argomenti e lo rende a fine istruzione, come upstream; `@Variabile` ne dà l'indirizzo (`TPeLinker.Create`, `DllOf`, `LinkViaPeLinker`, `TThread.Start`).
- **Argomento `var` che è un elemento di un array** di valori semplici: l'indirizzo dell'elemento, con il controllo dei limiti di una lettura (i due `EmitFormatCall`).
- **`for` su una variabile che altro codice raggiunge per indirizzo:** letta e scritta nel suo posto a ogni passo (`TX86_64Backend.VarOperand`).
- **Oggetto tenuto da una variabile globale.** Upstream lo legge dopo aver valutato gli argomenti e lo trattiene per la durata della chiamata. L'IR lo leggeva prima degli argomenti e senza trattenerlo: **era una differenza da upstream**, visibile se un argomento o il metodo stesso sostituiscono l'oggetto nella variabile (`globalrecv.pas` lo prova: stampa `late(arg)`). Ora l'ordine e il riferimento sono quelli di upstream, per tutte le chiamate di questo tipo già generate dall'IR. In più sono accettate le proprietà con getter di un oggetto globale, anche indicizzate (`FillGenericDepHashes`).
- **Byte di una stringa che è un campo** (`Sec.Data[I]`), con il controllo dei limiti (`ParseElfObject`).
- **`PChar` del risultato di una chiamata.** Come per `UpCase`, upstream non rilascia mai quella stringa; l'IR riproduce la perdita, per la stessa ragione. Il caso si aggiunge all'elenco delle cose da segnalare a upstream.
- **`Pointer(@Routine)`** (`_LeakTrackerEnable`).

Programmi di prova: `methodptr2.pas` (188 blocchi allocati, 186 liberati in entrambe le build) e `globalrecv.pas` (124 e 121: i tre in meno sono le stringhe perse da `PChar`, uguali nelle due build).

Verifiche: `unit.sh` 90 test; `check.sh --self` (53 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

**Restano 16 routine** (99,5% dall'IR): 2 con `Format` di un float, 5 con array aperti, 4 con `Float32`, 3 legate alle closure, `CopyStream` (`Supports`) e `TElfObjectWriter.Finish` (array fisso locale di oggetti).

## 47. `Float32`, array aperti e ultimi casi singoli: da 3178 a 3191 routine (16 dicembre 2026)

- **`Float32`.** L'IR aveva già il tipo `f32`; mancava l'emettitore. Un valore a 32 bit sta dove starebbe un intero, nella metà bassa; nessuna operazione calcola su di esso tranne le due conversioni (`fptrunc` = `cvtsd2ss`, `fpext` = `cvtss2sd`): i calcoli si fanno a 64 bit, come in upstream. Parametro e argomento viaggiano nei registri `%xmm`. Nel lowering: parametri, locali, `Float32(X)`, lettura dove serve un valore a 64 bit (i due `SingleBits`, i due `HandleDirective`).
- **Array aperti.** Il parametro sono due parole: dove iniziano gli elementi e l'ultimo indice. Lato chiamato: `High`, `Length`, `Low`, lettura di un elemento con il controllo dei limiti che upstream fa (indice senza segno minore dell'ultimo più uno); solo `const array of string`. Lato chiamante: solo un elenco di stringhe scritte nel programma, messe in un blocco del frame (upstream fa posto sullo stack). Un elemento calcolato non era accettato in questo incremento (lo è dal §49). *Correzione:* qui era scritto che upstream in quel caso perde un riferimento; era una lettura sbagliata dell'asm. Il riferimento che upstream prende è l'unico che una stringa appena fatta riceve, ed è reso dopo la chiamata: 50 chiamate con elementi calcolati, 356 blocchi allocati e 354 liberati, nessuna perdita (`IndexStr`, `IndexText`, `JoinStr`, `DefinePointerAliases`, `RegisterBuiltins`).
- **`Format` con un float a 64 bit**: etichetta 2 e i bit del valore (`FloatSigDigits`, `FloatToStrF`).
- **Array fisso di oggetti o di stringhe come locale**: un blocco del frame i cui elementi sono rilasciati all'uscita in ordine, al posto che la variabile ha fra le altre, come upstream (`TElfObjectWriter.Finish`). Il programma di prova lo verifica con un distruttore che registra l'ordine.
- **`Supports(Obj, IIntf, Dest)`**: `_ImplementsInterface`, poi `_GetItab`; riferimento all'oggetto, rilascio di ciò che la destinazione teneva, tabella e oggetto memorizzati in quest'ordine (`CopyStream`).

Programmi di prova: `f32vals.pas`, `openarr.pas` (comprende l'indice fuori dai limiti), `tail2.pas`; stessa uscita e stessi blocchi di upstream. Il test unitario che si aspettava il rifiuto del `Float32` ora verifica le due conversioni.

Verifiche: `unit.sh` 90 test; `check.sh --self` (56 programmi, auto-ricompilazione identica, stessi blocchi allocati e liberati); `suite.sh` (stesso resoconto nelle due build); `workloads.sh` (33 esecuzioni identiche).

**Restano 3 routine**: `TPeLinker.CollectUnwindRanges` e le sue due closure.

## 48. Closure: tutte le 3194 routine dall'IR (16 dicembre 2026)

Le ultime tre routine erano `TPeLinker.CollectUnwindRanges` e le sue due closure. Il caso coperto è quello che serviva, e solo quello: **closure che con la routine in cui sono scritte non condividono nulla, oppure il solo `Self`**. Nessuna variabile della routine vive allora nell'ambiente. Una closure che cattura una locale o un parametro, un ambiente di blocco, `[Weak Self]`, una closure assegnata a una variabile o ricevuta come parametro restano a upstream.

- **La routine che le contiene.** In un metodo upstream crea comunque un ambiente con `Self`: `_ClassAlloc` con la routine di pulizia `_FieldCleanup_…__env_N`, un riferimento tenuto dal frame, `Self` memorizzato. Se una closure usa davvero `Self` l'ambiente gli prende un riferimento, che la pulizia rende; altrimenti upstream marca il campo come non contato e nessuno tocca il conteggio. All'uscita l'ambiente è rilasciato per primo, prima delle locali.
- **La closure passata dove è scritta.** Le due parole che il passo semantico le riserva (routine e ambiente) sono un blocco del frame che possiede il riferimento all'ambiente: rilascio di ciò che c'era, indirizzo della routine sollevata, ambiente con un riferimento in più (o `nil` fuori da un metodo); alla chiamata va l'indirizzo delle due parole.
- **La routine sollevata** (`__closure_N`): una routine qualsiasi il cui primo parametro è l'ambiente; in un metodo `Self` è letto da lì, in prestito.

Il riferimento a `Self` mancava nella prima stesura: il programma di prova (`closures.pas`, con una closure che legge un campo di `Self`) è andato in errore di segmentazione alla seconda chiamata, e il confronto con l'asm di upstream ha mostrato la differenza. Senza quella closure nel programma di prova l'errore non si sarebbe visto, perché le closure del compilatore non usano `Self`.

Programma di prova: `closures.pas` (fuori da un metodo, in un metodo, due closure nella stessa routine, uscita per eccezione): stessa uscita, 1403 blocchi allocati e 1401 liberati in entrambe le build.

Verifiche: `unit.sh` 90 test; `check.sh --self` (57 programmi; il compilatore con **3194 routine dall'IR e 0 da upstream** ricompila il compilatore in modo identico; stessi blocchi allocati e liberati; frame 957760 byte contro 1274240); `suite.sh` (stesso resoconto nelle due build: libreria 1210 test OK, compilatore 6369 test con l'unico fallimento che ha anche upstream); `workloads.sh` (33 esecuzioni identiche).

**Cosa vuol dire e cosa no.** Ogni routine del compilatore Blaise è ora generata dall'IR su x86-64 Linux. Non vuol dire che l'IR copra tutto il linguaggio: ogni forma non coperta continua a essere rifiutata e lasciata a upstream, e un programma diverso dal compilatore può ancora averne. Restano fuori arm64 (serve l'emulatore) e la tappa 6.

Da segnalare a upstream, se e quando si decide di farlo (nulla è stato inviato): la stringa persa da `UpCase` e da `PChar` sul risultato di una chiamata; le copie di `TParsedLine` per riga nell'assemblatore. *Correzione:* in questo elenco c'era anche una perdita sugli elementi calcolati di un letterale passato a un array aperto; non esiste (vedi la correzione nel §47) e non va segnalata.

## 49. Oltre il compilatore: le suite di test come misura (16 dicembre 2026)

Con il compilatore tutto dall'IR, la misura della copertura passa ai due programmi più grandi che abbiamo oltre a lui: il runner dei test della libreria standard e quello dei test del compilatore. Compilati con `--mir --mir-report`, all'inizio lasciavano a upstream **1451 routine** (1117 su 4403 il primo, 334 su 10406 il secondo). I motivi di rifiuto, contati, dicono da dove cominciare.

Primo incremento, da 1451 a **936** (889 e 47):

- **Array aperti, in generale.** Elementi interi, booleani, caratteri, enumerazioni e stringhe, ognuno alla sua larghezza; parametro `const` o per valore (upstream non copia nemmeno quello per valore). Lato chiamante: elenco con elementi calcolati, valutati nel posto che l'argomento ha fra gli altri; elenco vuoto (ultimo indice -1); array dinamico (i suoi elementi e la lunghezza meno uno); inoltro di un array aperto ricevuto. Una stringa appena fatta messa nell'elenco riceve lì il suo unico riferimento, reso dopo la chiamata: nessuna perdita (vedi la correzione nel §47).
- **Globali con lo stesso nome in più unit.** L'etichetta non si poteva decidere e la routine restava a upstream. Ora, fra le etichette possibili, vale quella che il corpo fatto da upstream per quella routine nomina, se ne nomina una sola (`TAsmModule.RoutineNames`): come per `itab_` e `__DynElems_`, si legge e non si rifà la regola del backend.
- **Built-in**: `PosEx`, `GetTempDir`, `Int64ToStr`.

Programmi di prova: `openarr2`, `openarr3`, `openarr4` (ordine di valutazione), `builtins5`: stessa uscita e stessi blocchi nelle due build.

Verifiche: `unit.sh` 90 test; `check.sh --self` (il compilatore, 3194 routine dall'IR, si ricompila identico; stessi blocchi; frame 957760 byte contro 1274240); `suite.sh` — che qui è la verifica vera, perché esegue proprio le routine appena passate all'IR: stesso resoconto nelle due build (libreria 1210 test OK; compilatore 6369 test con l'unico fallimento di upstream); `workloads.sh` 33 esecuzioni identiche.

Restano, in ordine di frequenza: parametri e valori `class of` (circa 130), routine senza corpo ordinario (82, le atomiche), scrittura di un carattere in una stringa ricevuta per riferimento (57), metodi di record (93), membri di una globale (48), parametri `var` di array fissi (58), closure che catturano variabili (44).

## 50. Riferimenti a classe, caratteri nelle stringhe, e un difetto nelle routine annidate (16 dicembre 2026)

Secondo incremento sulla misura delle due suite: da 936 a **803** routine lasciate a upstream (758 e 45).

- **Riferimenti a classe (`class of`) come valori.** Il valore è l'indirizzo di `typeinfo_<classe>`: un puntatore semplice, niente di contato. Parametri, locali, risultati, campi, il nome di una classe usato come valore, il confronto `=`/`<>` (anche con `nil`), che upstream fa sulle metà basse a 32 bit e l'IR ripete. La chiamata attraverso un riferimento a classe (`C.Create()`) resta a upstream.
- **Scrittura di un carattere in una variabile stringa** (`S[I] := …` su una locale, su `Result`, su un parametro `var`): indice, byte, poi `_StringUnique` sulla stringa, rimessa al suo posto, controllo (stringa vuota o indice oltre la lunghezza: `_Raise_RangeError`) e scrittura.
- **Un difetto che c'era già.** Una routine annidata che usa un parametro `var` o `out` della routine che la contiene riceve da upstream il posto del frame che tiene l'indirizzo, e lo segue due volte; l'IR le passava l'indirizzo stesso. Nel compilatore il caso non c'è, quindi l'auto-ricompilazione non poteva vederlo; l'ha visto `suite.sh` appena `TScramServer.HandleClientFinal` è passata all'IR (errore di segmentazione nel runner della libreria). Ora l'IR tiene l'indirizzo in un posto del frame e passa quello. Il programma `nestedref` lo copre: con la build precedente va in errore di segmentazione, ora dà l'uscita e i blocchi di upstream. **Le build pubblicate prima di questo commit hanno il difetto** per i programmi con quella forma.
- **Un errore mio nel commit precedente**, già corretto in `d660985`: il nuovo programma di prova aveva preso il nome di uno esistente (`builtins2`) e l'aveva sostituito.

Programmi di prova: `classrefs`, `strwrite` (anche i due errori di indice), `nestedref`.

Verifiche: `unit.sh` 90 test; `check.sh --self` (64 programmi con gli stessi blocchi; il compilatore, 3194 routine dall'IR, si ricompila identico); `suite.sh` stesso resoconto nelle due build (libreria 1210 test OK; compilatore 6369 test con l'unico fallimento di upstream); `workloads.sh` 33 esecuzioni identiche.

Da notare, non verificato oltre: upstream confronta i riferimenti a classe a 32 bit (`cmpl`); con indirizzi oltre i 4 GB due classi diverse potrebbero risultare uguali. Possibile segnalazione, da verificare prima.

Restano (803): routine senza corpo ordinario (82, le atomiche), metodi di record (`TAtomicInt64`, `TUuid`, `TRandom`: circa 94), membri di una globale (48), built-in (`Move`, `FillByte`, `Sleep`, `GetTempFileName`, `DoubleToStr`: circa 41), parametri `var` di array fissi (circa 60), closure che catturano variabili (44), una globale `GHandler` ancora ambigua (24), cast `Int32` di un puntatore (19), chiamate attraverso un riferimento a classe (15), e una coda di casi singoli.

## 51. Nuovo traguardo: generatore indipendente ed emissione binaria (16 dicembre 2026)

**Decisione.** Il traguardo non è più «zero rifiuti nelle due suite» ma il **livello B**: upstream non genera più né codice né dati, e non assembla né collega. Di upstream restano, usati come libreria e non modificati: lexer, parser, analisi semantica, caricamento delle unit, e i sorgenti di runtime e libreria standard. Resta anche come **termine di confronto** nelle verifiche, non come pezzo della compilazione.

### Correzione al §48: «tutte le 3194 routine» non è tutto il compilatore

Il driver conta e abbassa le routine che incontra percorrendo le dichiarazioni. Nel binario del compilatore le etichette di codice sono **4777**. Oltre alle 3194 ci sono:

| Cosa | Quante | Oggi |
|---|---|---|
| Metodi delle istanze di classi generiche (`TList<…>`, `TDictionary<…>`, …) | circa 1135 | mai percorsi: sempre di upstream |
| Routine annidate | circa 46 | mai percorse come routine a sé |
| `main`, `blaise_program_teardown` | 2 | di upstream |
| Routine fatte dal backend: `_FieldCleanup_*` (348), `__DynElems_*` (6), `itab_*` nel codice (28), inizializzazione e chiusura delle unit (18) | 400 | di upstream |

Quindi il §48 va letto così: **3194 delle circa 4375 routine con un corpo Pascal** (73%), non tutte. Le suite hanno la stessa lacuna, in più dei rifiuti contati al §50.

### Che cosa manca, per parti

1. **Percorrere tutto.** Istanze generiche e routine annidate nel conteggio e nell'abbassamento. Da qui il totale è quello vero.
2. **Tutto il linguaggio usato.** Zero rifiuti su compilatore e due suite (le fasi del piano precedente: built-in, metodi di record, globali, array fissi, interfacce, closure che catturano, coda). Le 82 routine in assembly scritto a mano si copiano come sono.
3. **Routine che il backend inventa.** Pulizia dei campi, rilascio degli elementi, tabelle delle interfacce, inizializzazione e chiusura delle unit, `main`.
4. **Dati.** Pool delle stringhe, informazioni di tipo, vtable, tabelle dei metodi pubblicati, nomi delle classi, globali, variabili per thread, tabelle di costanti, importazioni, tabelle di unwind, informazioni di debug.
5. **Modulo intero senza upstream (livello A).** `blaise-mir` scrive tutto l'assembly; una forma non coperta diventa un errore di compilazione. Il generatore di upstream non è più chiamato.
6. **Codificatore x86-64 nostro.** Dalle istruzioni ai byte, verificato byte per byte contro l'assemblatore di upstream sullo stesso testo.
7. **Oggetti ELF e collegamento nostri.** Compresi gli oggetti del runtime (oggi compilati chiamando il compilatore upstream) e il collegamento dinamico con libc quando serve.
8. **`blaise-mir` compila sé stesso.** Tolto il compilatore upstream anche dalla costruzione.

### Ordine e verifica

Nell'ordine scritto: ogni parte tiene verde la catena (`unit`, `check --self`, `suite`, `workloads`), che confronta con upstream uscita e blocchi allocati e liberati. Fino alla parte 5 il ripiego su upstream resta acceso e misura ciò che manca; alla 5 si spegne. La 6 ha un confronto esatto (stessi byte); la 7 si verifica sull'esecuzione.

### Dimensione, detta chiaramente

Il backend di upstream è di circa 30 000 righe, assemblatore, scrittore ELF e linker altre 8 000; il nostro oggi ne ha 13 000 e copre i corpi delle routine. Le parti 1–5 sono settimane di lavoro, la 6–8 altre settimane. Fuori dal traguardo: arm64, Windows, macOS, front-end e runtime nostri (livello C).

Una forma che obbligherebbe a divergere da upstream nel comportamento non si può più «lasciare a upstream» dopo la parte 5: va decisa caso per caso, e segnalata.

### Il costo che resta per sempre

Runtime e libreria standard restano quelli di upstream, e il runtime legge strutture che oggi upstream genera: vtable, informazioni di tipo, tabelle dei metodi, formato di stringhe e array, tabelle per le eccezioni. Al livello B le scriviamo noi, e devono essere uguali alle sue. Oggi un cambiamento di upstream in una di queste arriva gratis spostando il pin; dopo andrà rifatto a mano, e un disallineamento dà errori in esecuzione, non in compilazione. Lo stesso vale per ogni nuova forma del linguaggio: senza ripiego è un errore finché non la copriamo.

Come lo si tiene sotto controllo:

- **Il pin resta fisso e si sposta di rado**, per decisione e non per abitudine.
- **Il generatore di upstream resta nelle verifiche come termine di confronto.** A ogni spostamento del pin un controllo confronta, programma per programma, i dati che scriviamo con quelli che scrive upstream (stesse etichette, stessi byte nelle sezioni di dati), oltre alla catena. Una struttura cambiata si vede lì, prima che in esecuzione.
- Il ripiego su upstream resta disponibile dietro un'opzione, per sapere subito quali forme nuove mancano dopo uno spostamento.


## 52. Parte 1 del §51: il driver percorre tutto (16 dicembre 2026)

Il driver ora abbassa anche i metodi delle istanze di classi e record generici, le istanze di metodi generici (liste `GenericInstances`, `GenericRecordInstances`, `GenericMethodInstances` di ogni unit e del programma) e le routine dichiarate dentro un'altra. Un'istanza elencata da più unit è abbassata una volta sola.

**Il totale vero sul compilatore è 4377 routine con un corpo Pascal: 4008 dall'IR (91,6%), 369 ancora di upstream.** Le 814 in più passate senza scrivere una riga di abbassamento sono quasi tutte metodi di `TList<T>` e `TDictionary<K,V>`.

Le 369 rimaste: parametri che sono closure (273: `Where`, `Sort`, `Map` e simili delle collezioni), routine annidate che usano variabili della routine che le contiene (46), parametri array aperti di oggetti (40), routine generiche (2), indirizzo di qualcosa che non è una variabile (8).

Verifiche: catena completa verde; il compilatore con 4008 routine dall'IR si ricompila identico, con gli stessi blocchi allocati e liberati; le due suite danno lo stesso resoconto.

Insieme, registrati nel commit precedente: `Move`, `FillByte`, `Sleep`, `GetTempFileName`, `DoubleToStr`, `Pointer` di un riferimento a classe, cast di un indirizzo a intero (programma `builtins6`).

## 53. Parametri closure, corpi delle routine annidate, array aperti di oggetti: 4361 su 4377 (16 dicembre 2026)

- **Una closure ricevuta come parametro.** Arriva l'indirizzo delle due parole (routine, ambiente); la routine ne tiene una copia nel frame che non possiede nulla. La chiamata è quella di un puntatore a metodo: argomenti, ambiente letto e trattenuto, chiamata con l'ambiente per primo, ambiente reso. Passata a un'altra routine, va l'indirizzo della copia.
- **Il corpo di una routine annidata.** I posti delle variabili della routine che la contiene arrivano prima dei suoi parametri, nell'ordine di `CapturedVars`. `Self` è letto una volta dal posto ricevuto; per un parametro `var`/`out` del genitore il posto tiene l'indirizzo, letto una volta all'ingresso; ogni altra variabile si usa attraverso il posto. Solo un livello di annidamento.
- **Array aperti di oggetti e puntatori**, dal lato di chi li riceve, e passati da un array dinamico o inoltrati.

Sul compilatore: **4361 routine dall'IR su 4377**; restano 16. Nelle due suite, con il conteggio vero: 16 123 dall'IR, 930 a upstream (di cui 82 in assembly scritto a mano).

Il §51 ha ora un paragrafo sul costo permanente del livello B (allineamento alle strutture del runtime a ogni spostamento del pin) e su come tenerlo sotto controllo.

Programmi di prova: `closureparams`, `openarr5`; `nestedref` ora esercita anche i corpi annidati. Catena completa verde: il compilatore con 4361 routine dall'IR si ricompila identico, stessi blocchi; le suite danno lo stesso resoconto.

## 54. Il compilatore: 4375 routine su 4375 (16 dicembre 2026)

Le ultime 16: una routine annidata che chiama sé stessa o una dichiarata accanto (passa i posti che ha ricevuto), l'indirizzo di ciò a cui un puntatore punta (`Move(P^, Q^, N)` in `TDictionary.Compact`), e due modelli di metodi generici (`TList<T>.Map<R>`, `Reduce<R>`) che il driver contava ma per cui non esiste codice: esiste solo per le loro istanze.

**Ogni routine del compilatore con un corpo Pascal è ora generata dall'IR: 4375 su 4375**, sul totale che comprende istanze generiche e routine annidate. Restano di upstream, nel compilatore, solo le 400 routine che il backend inventa, `main` e la chiusura del programma: sono la parte 3 del §51.

`blaise-mir` stesso, compilato con `--mir`: 4716 routine su 4743; le 27 mancanti sono due forme (`Inc` su un elemento di array, elenco di oggetti scritto in una chiamata con array aperto).

Programma di prova: `nestedsib`. Catena completa verde.

## 55. blaise-mir stesso: 4743 su 4743 (16 dicembre 2026)

- **`Inc`/`Dec` su un elemento intero di un array** (dinamico o fisso, locale o campo): il posto è trovato e controllato una volta, poi il passo, poi lettura, somma e scrittura alla larghezza dell'elemento.
- **Elenco di oggetti scritto in una chiamata** (`Call('x', [A, R(N), TOp.Create(1)])`): l'elenco prende in prestito; un oggetto creato per l'elenco vive fino alla fine dell'istruzione e lì è reso dall'ultimo al primo (`DeferNativeRelease` di upstream), dopo i temporanei degli argomenti ordinari, che sono resi alla chiamata.

`blaise-mir` compilato con `--mir`: **4743 routine su 4743**. Il compilatore: 4375 su 4375. Nelle due suite restano 895 routine a upstream (857 nella libreria standard, 38 in quella del compilatore), 82 delle quali in assembly scritto a mano.

Programmi di prova: `incelem`, `openarr6`. Catena completa verde (70 programmi).

## 56. Il conteggio vero, i metodi dei record, i record attraverso puntatori e closure (16 dicembre 2026)

**Il conteggio era ancora ottimista.** La visita non incontrava i metodi dei record non generici: non erano né «dall'IR» né «tenuti», semplicemente assenti. Il resoconto ora parte dall'assembly di upstream: conta ogni routine che contiene, e dice quante la visita non ha incontrato (`unmet`), separando quelle che il backend inventa (`_FieldCleanup_*`, `__DynElems_*`, `itab_*`, `main`). Sul compilatore: 4743 routine nell'assembly = 4375 dall'IR + 349 del backend + 19 (inizializzazione e chiusura delle unità, chiusura del programma). Il «4375 su 4375» regge. Nella libreria standard no: i metodi dei record erano 212.

- **Metodi dei record.** `Self` è l'indirizzo del record; con un risultato record il posto del risultato viene prima di `Self`; un metodo `static` non ha `Self`. La chiamata passa l'indirizzo del record: una locale, un parametro, un campo, una globale.
- **Record attraverso un puntatore** (`P^ := V`, `V := P^`, è il `TList<T>` di un record con campi contati): la copia di sempre, un riferimento in più a ciò che la sorgente tiene, uno in meno a ciò che teneva la destinazione, poi i byte.
- **Record passato a una closure**: va il suo indirizzo, chi è chiamato lo copia.

Nelle due suite: da 1000 (conteggio vero) a 671 routine rimaste a upstream.

Programmi di prova: `recmethods`, `genrecs`. Catena completa verde (72 programmi).

## 57. Array a dimensione fissa come parametri e risultati; record temporanei resi alla chiamata (16 dicembre 2026)

- **Array fissi senza nulla di contato.** Viaggiano come i record: per indirizzo in ogni modo di passaggio; chi li riceve per valore o `const` ne fa una copia nel frame; un risultato si scrive nel posto che il chiamante passa per primo, azzerato prima che gli argomenti siano valutati. `A := B` fra array interi copia i byte. Un risultato di 16 byte o meno resta a upstream: non ho guardato come torna.
- **Un record restituito dalla chiamata di un argomento** è reso quando la chiamata che lo usa ritorna, come fa upstream, e non alla fine dell'istruzione: `if P(Get(I)) then Exit` non lascia più nulla in sospeso all'uscita.
- **Le routine scritte in assembly** (`assembler; nostackframe`, 82 nella libreria standard) sono contate a parte nel resoconto: non c'è nulla da generare, il testo resta com'è.

Nelle due suite: 500 routine rimaste a upstream (462 + 38).

Programma di prova: `fixedarr`. Catena completa verde (73 programmi).

## 58. Insiemi piccoli, costruzione per riferimento di classe, AfterConstruction (17 dicembre 2026)

- **Insiemi fino a 64 membri.** Sono una maschera di 32 o 64 bit, senza segno: variabili, campi, parametri e risultati come ogni intero di quella larghezza. Unione, differenza e intersezione sono `or`, `and not`, `and`; l'uguaglianza confronta le maschere; `X in S` legge il bit, e non trova nulla per un membro oltre la larghezza dell'insieme; un letterale somma i membri noti alla compilazione e poi il bit di ciascuno calcolato in esecuzione; `Include`/`Exclude` cambiano il posto. L'inclusione (`<=`, `>=`) e gli insiemi più larghi (una mappa di byte gestita dal runtime) restano a upstream.
- **`C.Create(...)` con `C` riferimento di classe**: `_ClassCreate` fa l'istanza dalle informazioni di tipo, col primo riferimento già preso; costruttore e `AfterConstruction` passano dalla tabella dei metodi dell'istanza.
- **`AfterConstruction` dopo un costruttore chiamato per nome**: l'implementazione che la classe ha in tabella, chiamata per nome; quella di `TObject` è vuota e non si chiama.

Nelle due suite: 417 routine rimaste a upstream (394 + 23).

Programmi di prova: `smallsets`, `metacreate`. Catena completa verde (75 programmi).

## 59. Closure che condividono variabili con la routine, indirizzo di un array fisso (17 dicembre 2026)

- **Ambiente delle closure.** Quando una closure usa variabili della routine in cui è scritta, quelle variabili vivono in un blocco contato (l'ambiente) che la routine alloca all'ingresso e rilascia all'uscita; la closure lo riceve come primo parametro nascosto. Una **locale** condivisa non ha più posto nel frame: è il campo dell'ambiente. Un **parametro** condiviso mantiene il suo posto e il suo riferimento, e il valore è copiato nel campo, che prende un riferimento proprio (restituito dalla pulizia dell'ambiente). Da lì in poi routine e closure leggono e scrivono lo stesso campo. Restano a upstream: ambienti di blocco (closure dentro un ciclo), `[Weak Self]`, `Result` o un parametro per riferimento condivisi.
- **`@A` con `A` array fisso di valori semplici** (variabile, campo): l'indirizzo del primo elemento. Copre anche `FillByte(Self.FBlock, …)`.
- Corretto un indicatore di possesso lasciato com'era da un riferimento di classe usato come valore (`Hmac(TSha256Digest, …)`): rifiutava routine che non avevano nulla di posseduto.

Nelle due suite: 337 routine rimaste a upstream (314 + 23).

Programmi di prova: `closureenv`, `closureenv2`, `arrayaddr`. Catena completa verde (78 programmi).

## 60. Risultati in due registri, valori a 32 bit in virgola mobile (17 dicembre 2026)

- **Record di 16 byte fatti di interi** (`TUuid`, coppie di `Int64`): tornano in `rax:rdx`. L'IR ha per questo un `ret` a due valori e `callhi`, che legge la seconda parola subito dopo una chiamata (il verificatore esige che la segua). Upstream sposta sempre sedici byte, anche per un record di 9–15: quelli restano a upstream, come i record di 1, 2 o 4 byte.
- **Un valore messo in un posto `Float32`** che non è già a 32 bit (un `Float64`, un intero, un letterale): calcolato a 64 bit e ristretto dove viene scritto.

Nelle due suite: 300 routine rimaste a upstream (277 + 23).

Programmi di prova: `pairresult`, `float32conv`. Catena completa verde (80 programmi).

## 61. Array aperti: `var`, elementi float e record; array fissi di record (17 dicembre 2026)

- **Parametro `var` ad array aperto**: stessa forma degli altri (inizio degli elementi, ultimo indice); la scrittura di un elemento fa indice e controllo, poi il valore, poi la scrittura, nell'ordine di upstream. `Inc`/`Dec` e `@` su un elemento.
- **Elementi `Float64`, `Float32`, record** letti dove li tiene il chiamante.
- Il **controllo dell'indice** che il passo semantico mette attorno all'indice di un array aperto (`__IndexCheck(I, High(A))`) è abbassato come quello degli array fissi: vale ovunque serva l'indice.
- **Un array fisso passato a un parametro ad array aperto**: il suo indirizzo e l'ultimo indice contato da zero. Lista di float scritta alla chiamata.
- **Array fissi di record semplici** (locali, campi, parametri): trattati come gli array fissi di valori semplici.

Nelle due suite: 258 routine rimaste a upstream (237 + 21).

Programmi di prova: `openarr7`, `fixedrecarr`. Catena completa verde (82 programmi).

## 62. Interfacce in campi, variabili di modulo e parametri `const` (17 dicembre 2026)

Le due parole di un valore di interfaccia (oggetto, tabella dei metodi) si leggono e si scrivono ovunque stiano, non più solo nelle variabili della routine:

- **Dove stanno.** Una variabile della routine le tiene nel frame; un campo le ha affiancate; una variabile di modulo ha un'etichetta per ciascuna (`<nome>_obj`, `<nome>_itab`).
- **Chiamata attraverso un campo o una variabile di modulo**: le due parole si leggono dopo gli argomenti e l'oggetto prende un riferimento per la durata della chiamata (la chiamata può dare al posto un altro oggetto). Solo una variabile locale o un parametro per valore ne fanno a meno, perché tengono già il riferimento.
- **Assegnazione** a un campo o a una variabile di modulo: da `nil`, da un oggetto (con la tabella della sua classe), dal risultato di una chiamata, da un altro valore di interfaccia (l'oggetto prende un riferimento, il posto restituisce il suo, poi si copiano le due parole).
- **Parametro `const`**: le due parole in un blocco del frame, senza riferimento proprio; una chiamata attraverso di esso lo prende per la sua durata.
- Passaggio come argomento e confronto con `nil` da campi e variabili di modulo.

Nelle due suite: 179 routine rimaste a upstream (158 + 21).

Programmi di prova: `intfplaces`, `intfglobal`. Catena completa verde (84 programmi); un test di unità aggiornato per la numerazione dei registri.

## 63. Costruttore come istruzione, puntatori `cdecl`, array fissi nei campi (17 dicembre 2026)

- **`TFoo.Create(...)` come istruzione**, con il risultato scartato: l'analisi semantica la rende una costruzione attraverso la classe come valore; il runtime crea l'istanza con il primo riferimento, costruttore e `AfterConstruction` passano dalla tabella dei metodi, e il riferimento viene restituito subito (l'oggetto è distrutto lì).
- **Chiamata attraverso una variabile di tipo procedurale `cdecl`**: su System V è la convenzione propria del bersaglio (per upstream `ForeignDiffers` è falso), quindi la chiamata è quella ordinaria. Erano i wrapper di OpenSSL della libreria standard (46 routine).
- **Array fisso intero assegnato a un campo** (di `Self`, di un altro oggetto, di un record): i suoi byte, con `memcpy`, come upstream.
- Campo di interfaccia di un altro oggetto: assegnazione con le regole della §62.

Nelle due suite: 114 routine rimaste a upstream (93 + 21).

Programmi di prova: `ctorstmt`, `cdeclptr`. Catena completa verde (86 programmi).

## 64. Variabili di thread contate, radice e funzioni matematiche, esterne `varargs` (17 dicembre 2026)

- **Variabile di thread che tiene un valore contato** (oggetto, stringa) o che è un record: upstream le dà un nodo (`_tvn_<etichetta>`) e ogni routine che la nomina, su qualunque percorso, chiama all'ingresso `_ThreadVarArm` con quel nodo, così il thread restituisce il valore quando finisce. Il costruttore dell'IR segna il punto d'ingresso (`ArmMark`) e vi inserisce una chiamata per nodo (`ArmNode`) quando il lowering incontra la variabile. La presenza del nodo nell'assembly dice se serve armare. Lettura, scrittura e chiamata di metodo seguono poi le regole di una variabile di modulo, all'indirizzo nel thread.
- **`Sqrt`**: nuova operazione `fsqrt` dell'IR (`sqrtsd`, come upstream). **`Ln`, `Cos`, `Sin`, `Exp`**: le routine del runtime (`_BlaiseLn`…).
- **Esterna `varargs`** (`fcntl`): gli argomenti oltre quelli dichiarati passano a larghezza piena, solo interi e indirizzi (upstream non imposta il conteggio dei float in `%al`).
- **Record con campi contati passato come `out`** da un campo o da una locale: upstream passa solo l'indirizzo; tolto il rifiuto.

Nelle due suite: 95 routine rimaste a upstream (74 + 21).

Programmi di prova: `threadobj`, `threadrec`, `mathcalls`. Catena completa verde (89 programmi).

## 65. RTTI degli attributi, condizioni che tengono un record, indirizzi (17 dicembre 2026)

- **Attributi**: `HasClassAttribute`, `GetClassAttribute`, `HasMethodAttribute`, `GetMethodAttribute`, `MethodAttributeCount`, `GetMethodAttributeAt` chiamano la routine omonima del runtime con la classe come valore, poi la classe dell'attributo o il nome del metodo, poi un indice. L'attributo restituito è preso in prestito.
- **`MethodAddress`** (nome non letterale), **`GetTempFileName`**, **`Exec`**.
- **Condizione di un `if` che legge un campo del record restituito da una chiamata**. Upstream si comporta in due modi, verificati sull'assembly: con un ricevitore scritto (`K.Give().Oid`, `Items[I].Oid`, una proprietà) restituisce ciò che ha letto subito dopo il confronto, prima del salto; senza ricevitore scritto (`Make().Name`, `Give().Oid` dentro un metodo) lo tiene fino alla fine dell'istruzione, e un `Exit`/`Break`/`Continue` nel ramo lo perde. L'IR svuota i blocchi della condizione prima del salto nel primo caso (le routine passano all'IR anche con un salto nel ramo); nel secondo la routine con il salto resta a upstream, con la sua perdita (`mrecords`, `condrecord2`). Un primo tentativo che svuotava sempre è stato fermato dalla catena: `mrecords` liberava un blocco in più.
- **`@`**: record che è un campo (anche dietro un puntatore), record di modulo, record locale con campi contati, carattere di una variabile stringa (indice, `_StringUnique` rimesso nella variabile, controllo sulla lunghezza, come upstream).

Nelle due suite: 68 routine rimaste a upstream (54 + 14).

Programmi di prova: `attrrtti`, `condrecord`, `condrecord2`, `addrplaces`. Catena completa verde (93 programmi).

## 66. `as` e `for … in` su un enumeratore (17 dicembre 2026)

- **`Obj as TClass`**: l'oggetto stesso, dopo che `_IsInstance` ha detto che è della classe; altrimenti `_Raise_InvalidCast`. Il riferimento resta di chi lo aveva.
- **`for X in Coll`** con `Coll` una classe che ha un enumeratore: l'enumeratore che `GetEnumerator` consegna va nella variabile che il front-end ha creato per lui (rilasciata all'uscita della routine); a ogni giro `MoveNext` e, se vero, `Current` nella variabile del ciclo, senza un riferimento in più. Una collezione restituita da una chiamata è tenuta nello stesso modo (`__ficoll_N`). `Break`, `Continue` ed `Exit` dal corpo. Restano fuori gli elementi record, interfaccia, array fisso, closure.

Nelle due suite: 63 routine rimaste a upstream (52 + 11).

Programma di prova: `ascastenum`. Catena completa verde (94 programmi).

## 67. Closure come valori (17 dicembre 2026)

Una closure sono due parole: la routine e l'ambiente (a +8), che è un oggetto contato.

- **Dove stanno**: una variabile della routine, la copia di un parametro ricevuto, un campo (di `Self` o di un altro oggetto), una variabile di modulo. `ClosurePlace` ne dà l'indirizzo.
- **Assegnazione** (`AssignClosure`): da un altro posto, l'ambiente della sorgente prende un riferimento, quello della destinazione lo rende, poi le due parole; `nil` rende l'ambiente e azzera; una closure scritta sul posto va diretta nella variabile (locale o di modulo) e, per un campo, prima nelle due parole che il front-end le riserva e da lì copiata. Come upstream.
- **Chiamata** attraverso un campo di `Self`, una variabile di modulo o una locale: argomenti, poi l'ambiente con un riferimento tenuto fino a fine istruzione, poi la routine. Anche come istruzione (`FProc()`).
- **`Assigned(F)`**: la prima parola.
- **Argomento**: l'indirizzo delle due parole di qualunque posto, non solo di un parametro ricevuto.

Restano fuori: il risultato di tipo closure, `nil` come argomento, il confronto con `nil`, la chiamata `Obj.Campo()`.

Nelle due suite: 53 routine rimaste a upstream (42 + 11).

Programmi di prova: `closureval`, `closureval2`. Catena completa verde (96 programmi).

## 68. Risultati closure, stringhe tenute vive, casi piccoli (17 dicembre 2026)

- **Risultato di tipo closure**: torna nei due registri del risultato. Chi chiama lo posa in due parole del frame, proprie di quella chiamata, che possiedono il riferimento all'ambiente. Verso una variabile (locale o di modulo): le due parole, poi il rilascio di ciò che la variabile teneva. Verso un campo nominato da solo in un metodo: copia come da una variabile e rilascio a fine istruzione. Verso un campo di qualcosa di scritto (`B.Fn := Mk(5)`): le due parole sopra il campo, **senza rilasciare ciò che teneva** — è una perdita di upstream, riprodotta. Come argomento: l'indirizzo, e rilascio a fine istruzione. Come istruzione: rilascio dell'ambiente.
- **`nil` a un parametro closure**: due parole azzerate del frame. **Closure confrontata con `nil`**: la prima parola. **`Obj.Campo(Args)`** con il campo una closure o l'indirizzo di una routine: il posto del campo preso prima degli argomenti, l'oggetto non trattenuto.
- **Stringhe tenute vive per la chiamata** (correzione, non copertura). Upstream dà un riferimento per la durata della chiamata a una stringa prestata a un parametro `const` o per valore quando qualcun altro può cambiarla: variabile di modulo, campo, ciò che un parametro `var` nomina, locale di cui si prende l'indirizzo o condivisa con una routine annidata, e ogni locale quando la routine chiamata prende anche una stringa per riferimento (o, in una chiamata d'interfaccia, un qualunque parametro per riferimento). L'IR lo faceva solo per le variabili di modulo e per i campi di qualcosa di scritto: nei casi restanti la routine chiamata poteva liberare la stringa che stava leggendo. L'uscita coincideva perché la memoria liberata non era ancora riusata. Ora `PinsStringArg` segue `ConstStrShape` di upstream (`FPinUnsafe` è il suo `FConstArgUnsafe`). Trovato confrontando, routine per routine, le chiamate ad AddRef/Release dei due eseguibili; il confronto non può fare da cancello perché l'IR omette apposta AddRef senza effetto (letterali, spostamenti), ma resta utile a mano. Le altre regole di upstream di questo genere (stringa tenuta mentre si valuta un indice, base presa in prestito) non sono state ripassate una per una.
- **Chiamata d'interfaccia con argomenti `var`/`out`**: l'indirizzo, come in ogni altra chiamata. **`SetLength` su un campo stringa.**

Nelle due suite: 41 routine rimaste a upstream (30 + 11).

Programmi di prova: `closureret`, `closurenil`, `closurefld`, `stringpin`, `fieldcalls`, `intfpin`. Catena completa verde (102 programmi).

## 69. Riceventi tenuti vivi, e altri casi singoli (17 dicembre 2026)

- **Ricevente tenuto vivo per l'istruzione** (correzione, non copertura). Un metodo può far cadere l'ultimo riferimento all'oggetto su cui gira (`Holder.Close()` che fa `Holder := nil`). Upstream dà quindi al ricevente un riferimento fino a fine istruzione, salvo quando la routine lo tiene già vivo da sé: `Self`, `Result`, una locale forte, un parametro per valore. Un campo, una variabile di modulo, un elemento, ciò che un parametro `var` o `const` nomina, una variabile condivisa con una routine annidata sono trattenuti. L'IR lo faceva solo per le variabili di modulo e per le interfacce. Ora `LowerMemberCall` segue `CallRecvHolds`/`RecvNameIsHeld` di upstream (`RecvHeld`, `RecvNameHeld`); niente trattenuta dentro l'operando di un `raise`, come upstream. Verificato su sedici forme, con gli stessi conteggi di AddRef/Release dei due eseguibili.
- Restano note, non ripassate: l'ordine fra lettura del ricevente e argomenti quando un argomento cambia il campo da cui il ricevente è letto; le trattenute di upstream attorno a builtin che non eseguono codice dell'utente (senza effetto osservabile); `:= nil` su un campo closure o un elemento, dove upstream chiama AddRef su nil.
- **Record per riferimento**: un record di modulo e un elemento record di un array passati a un parametro `var`/`out`.
- **`Pointer(chiamata())`** con un oggetto: il riferimento non è reso (perdita di upstream, riprodotta). **`Length(chiamata())`** su un array dinamico: misurato, poi reso.
- **Record di due parole preso come puntatore a metodo** (`TRunMethod(M)`): le due parole.
- **Carattere scritto in un campo stringa** (`FS[I] := B`, `Obj.FS[I] := B`): indice, byte, poi `_StringUnique` sul campo.
- **Array fisso restituito da una chiamata e dato a un campo**: blocco del frame azzerato, chiamata, poi i byte nel campo.
- **Membro indicizzato di un membro di una variabile di modulo** (`GW.Tasks[I]`).

Nelle due suite: 30 routine rimaste a upstream (20 + 10).

Programmi di prova: `refargs2`, `strfieldchar`, `recvhold`. Catena completa verde (105 programmi); un'attesa dei test d'unità aggiornata.

## 70. Insiemi oltre 64 membri, array fissi di record contati (17 dicembre 2026)

- **Insiemi di più di 64 membri** (`set of Byte`): una mappa di bit di al più 32 byte, trattata come un array fisso di byte (`IsBigSet`, accolto da `IsPlainStaticArray`): blocco del frame azzerato per una locale, copia propria per un parametro per valore o `const`, risultato nel blocco del chiamante. `LowerBigSet` dà l'indirizzo della mappa: un letterale è costruito membro per membro con `_SetInclude`, un'unione va in un blocco suo con `_SetUnion`, il resto è il posto della variabile, del campo o del risultato. `in` chiama `_SetIn`, e dà falso oltre la larghezza. Differenza e intersezione restano rifiutate.
- **Array fissi locali di record con campi contati** e **di array dinamici**: `CountedArrayFields` elenca i campi contati di ogni elemento, e tutto il resto (blocco azzerato, rilascio all'uscita e sotto eccezione) era già lì.
- **Array che è elemento di un altro array**: letto (`Table[K][J]`) attraverso `ArrayStorage`; scritto, con l'array interno letto una volta sola prima di indice e valore, come upstream.
- **Elemento contato passato per riferimento** (`Wipe(Table[K])`, `Swap(Names[0], Dyn[1])`).

Nelle due suite: 16 routine rimaste a upstream (9 + 7): closure e routine annidate (11), `for … in` (2), tipi locali (1), più due da rimisurare.

Programmi di prova: `bigsets`, `recarr2`, `elemrefs`. Catena completa verde (108 programmi).

## 71. `for … in` su insiemi, array ed elementi record (17 dicembre 2026)

- **Su un insieme**: l'insieme è valutato una volta in una variabile che il front-end ha già preparato; un indice prova in ordine ogni membro possibile e il corpo gira per quelli presenti (`_SetIn` per gli insiemi oltre 64 membri).
- **Su un array fisso o dinamico** di valori di una parola, stringhe o oggetti: un indice del ciclo, l'elemento letto dov'è, senza controllo dei limiti; per un array dinamico la lunghezza è riletta a ogni giro, come upstream. Array dato da una chiamata, elementi record: rifiutati.
- **Enumeratore che dà un record** (`for M in TList<TMatch>`): la chiamata a `Current` scrive nella variabile del ciclo, che prima rende ciò che teneva.

Nelle due suite: 13 routine rimaste a upstream (7 + 6), tutte closure, routine annidate o tipi locali.

Programmi di prova: `forinkinds`, `forinsets`. Catena completa verde (110 programmi).

## 72. Parte 2 chiusa: zero routine lasciate a upstream nelle due suite (17 dicembre 2026)

Le ultime tredici:

- **Routine annidate a più livelli.** Una routine dentro un'altra che è a sua volta annidata riceve i posti delle variabili che usa come ogni annidata; quella di mezzo passa avanti i posti che ha ricevuto e dà l'indirizzo delle proprie (`CaptureAddress`). Il tipo della variabile si cerca risalendo le routine che la racchiudono.
- **Array aperto come parametro di una routine annidata**: nessuna differenza nel passaggio, i posti delle variabili vengono prima.
- **Tipi dichiarati dentro una routine** che sono solo nomi per valori (procedure, puntatori, interi…). Classi, record e interfacce locali restano rifiutati.
- **Record catturato da una closure**: se non ha nulla di contato vive nell'ambiente come le altre variabili condivise.
- **Variabili dichiarate in un blocco** (`var X: T := …` come istruzione). Ogni volta che l'istruzione gira la variabile riparte: rende ciò che teneva ed è zero. Se una closure la condivide, l'istruzione fa un ambiente nuovo (quello del giro prima è reso) e la variabile vive lì: è l'idioma «una copia per giro». Il posto dell'ambiente del blocco è un posto gestito del frame, dopo quello dell'ambiente della routine, come in upstream.
- `Pointer(V)` con `V` variabile che tiene l'indirizzo di una routine.

**Misura.** Suite della libreria standard: 5362 routine dall'IR, 0 lasciate. Suite del compilatore: 11710, 0 lasciate. Compilatore: 4375, 0 lasciate. Restano di upstream, in ogni programma: le routine scritte in assembly (82 nella suite della libreria, copiate come sono per decisione), e quelle che il backend inventa — `_FieldCleanup_*`, `__DynElems_*`, `itab_*`, `main`, inizializzazione e chiusura delle unit, `blaise_program_teardown`, `_tvf_*` — che sono la parte 3.

Programmi di prova: `closurerec`, `blockvars`, `nesteddeep`. Catena completa verde (113 programmi).

## 73. Parte 3, primo passo: le routine di pulizia dei campi (17 dicembre 2026)

Prima routine che nessuna dichiarazione rappresenta: `_FieldCleanup_<T>`, che il runtime chiama quando l'ultimo riferimento a un'istanza se ne va. Nuova unità `mir.synth.pas`: costruisce la funzione direttamente nell'IR dalla forma del tipo, seguendo il percorso di upstream (`EmitFieldCleanupFn`, `EmitRecordFieldReleases`):

- prima il distruttore, quello della classe o del più vicino antenato che ne dichiara uno, con chiamata diretta;
- poi i campi nell'ordine del tipo (ereditati compresi): stringa, array dinamico, oggetto, interfaccia (la parola dell'oggetto), closure (l'ambiente, seconda parola), record annidato campo per campo, array fisso elemento per elemento; ogni parola è resa e poi messa a zero; campo `weak` → `_WeakClear`; campo non trattenuto saltato.

Il driver le installa (`MirInstall`) per le classi dichiarate, le istanze generiche, gli ambienti delle closure (di routine e di blocco) e per `TObject` e `TCustomAttribute`. Opzione `--mir-no-made` per lasciarle a upstream quando si cerca un guasto. Il rapporto distingue «made here» da «made by the backend and left» ed elenca queste ultime (`upstr`).

**Misura.** Suite della libreria: 541 costruite qui, resta `main`. Suite del compilatore: 637, resta `main`. Ancora di upstream: `main`, inizializzazione e chiusura delle unit, `blaise_program_teardown`, `_tvf_*` (e `__DynElems_*`, `itab_*` dove compaiono).

Programma di prova: `cleanups`. Catena completa verde (114 programmi).

## 74. `main`, teardown, sezioni delle unit, variabili di thread (17 dicembre 2026)

Le istruzioni che non sono il corpo di nessuna routine — quelle del programma, l'`initialization` e la `finalization` di una unit — passano dal lowering normale come corpo di una routine senza parametri né variabili (`LowerSection`), fra un «prima» e un «dopo» che non stanno nelle istruzioni (`TMirSection`, in `mir.synth` la lista di operazioni `TSectionPlan`):

- **`main`**: `_SetArgs` con i due parametri, `_BlaiseInit`, `_UnwindInit`, l'inizializzazione del layout della piattaforma, l'`_init` di ogni unit nell'ordine di caricamento, la registrazione delle variabili statiche delle istanze generiche, `_SetProgramTeardown`; poi le istruzioni; all'uscita `_RunProgramTeardown` e ritorno 0. Upstream non dà a `main` un frame per le variabili: tutto è a livello di modulo. Qui i temporanei stanno nel frame, ma ciò che il teardown deve poter rendere dopo un `Halt` resta dov'è in upstream: la variabile di un gestore (`on E: …`, che la semantica dichiara fra le variabili del programma senza marcarla globale) e le due parole di una closure scritta in `main`.
- **`blaise_program_teardown`**: variabili di thread del thread principale, variabili del programma nell'ordine di dichiarazione (comprese quelle nascoste), variabili statiche delle classi, `_fini` delle unit in ordine inverso, `_StaticSlotsRelease`. L'elenco dei rilasci è confrontato con quello del corpo di upstream: se differisce la routine resta sua (finché upstream fa da oracolo).
- **`<Unit>_init` / `<Unit>_fini`**: registrazioni, istruzioni; istruzioni, poi i rilasci delle variabili della unit (interfaccia, poi implementazione), come `EmitUnitGlobalReleases`. Upstream non le mette nella tabella di unwind: anche qui restano fuori.
- **`_tvf_<variabile>`**: ciò che un thread fa della propria copia quando finisce: prima nil, poi il rilascio (`EmitThreadVarFini`).

Lungo la strada: contatore di `for` che è una variabile di modulo (letta e scritta dov'è a ogni passo); il nodo di una variabile di thread di tipo interfaccia ora viene armato anche in lettura (prima l'ordine dei rilasci a fine thread poteva differire).

**Misura.** Nelle due suite e nel compilatore nessuna routine con `.type` resta di upstream, a parte quelle scritte in assembly: 670 e 887 costruite qui. Nei 117 programmi di prova `main` resta di upstream in 5 (membro di una variabile globale in forme non coperte, `Write` di un `Float64`, un `for … in`).

**Quello che il rapporto non vedeva.** Upstream emette codice anche fuori dalle routine con `.type`: i ganci `__DynElems_<n>` (trattenere o rendere gli elementi di un array di record), i trampolini delle tabelle `itab_*` (tre istruzioni: salto attraverso la vtable), i ganci `.Lunw_agg*` a cui puntano solo i record di unwind delle routine di upstream, e le `<slot>_release` delle variabili statiche generiche. Sono i prossimi passi.

Programmi di prova: `mainbody`, `threadfini`, `unitsect`. Catena completa verde (117 programmi).

## 75. Ganci degli elementi fatti in proprio (17 dicembre 2026)

Quando un array dinamico di record (o di array fissi) con contenuto contato viene ridimensionato, il runtime chiama un gancio che trattiene o rende gli elementi. Upstream ne emette uno per tipo, `__DynElems_<n>`, numerato nell'ordine in cui il suo backend incontra i tipi, senza `.type`: finora il lowering risaliva al numero leggendo il corpo di upstream.

Ora il lowering chiede un gancio per il **tipo** (`TMirEnv.OwnElemHook`) e il driver, finite le routine, ne costruisce uno per ogni tipo chiesto, `__MirElems_<n>`, direttamente nell'IR (`SynthElemHook`): un ciclo sugli elementi che, secondo il modo, prende un riferimento per ogni parola contata o lo rende senza azzerarla — lo stesso percorso di upstream (`EmitManagedAddRefAt` / `EmitManagedReleaseAt` con `AZero` falso). È la prima routine **aggiunta** al modulo invece che sostituita (`TAsmModule.AddRoutine`), e la prima per cui il testo di upstream non serve più a niente: i suoi `__DynElems_*` restano nel file ma nessuna routine nostra li nomina.

Corretti lungo la strada due dettagli del passo precedente, letti dal sorgente di upstream: il teardown non azzera le parole di un aggregato globale dopo averle rese; il fine-thread di un aggregato rende e poi azzera.

Programma di prova: `elemhooks`. Catena completa verde (118 programmi).

## 76. Parte 3 chiusa: rilascio delle statiche generiche, e `main` quasi ovunque (17 dicembre 2026)

- **`<slot>_release`**: la routine che il runtime chiama, dopo la fine di ogni unit, per ogni variabile statica di un'istanza generica: il valore reso come lo rende la fine del programma, poi ogni byte a zero perché una seconda chiamata non faccia nulla (`EmitGenStaticReleaseRoutines`). Costruita con lo stesso piano di operazioni delle sezioni, più l'operazione «azzera».
- **`Write`/`WriteLn` di un float** (`_SysWriteDouble`, `_SysWriteSingle`): mancava, e `main` è dove si scrive di più.
- **`ClassName` dell'oggetto tenuto da una variabile di modulo** (in `main`: `E.ClassName` nel gestore).

**Stato della parte 3.** Tutto il codice con `.type` che upstream inventa è ora costruito qui: pulizia dei campi, `main`, teardown, `_init`/`_fini`, `_tvf_*`, `<slot>_release`; i ganci degli elementi sono nostri sotto nome nostro. Nei 120 programmi di prova `main` resta di upstream in uno solo (`genrecs`: un `for … in` non coperto). Restano di upstream, come codice: le routine scritte in assembly (copiate per decisione); i trampolini `itab_*_ivt<n>` (tre istruzioni ciascuno, nominati solo dalle tabelle `itab_*`, che sono dati: vanno con la parte 4); i ganci `.Lunw_agg*` e i `__DynElems_*`, che nessuna routine nostra nomina più e spariscono quando il testo di upstream non viene più copiato (parte 5).

Programmi di prova: `genstatics`, `writefloats`. Catena completa verde (120 programmi).

## 77. Parte 4, primo passo: il pool dei letterali stringa (17 dicembre 2026)

Un letterale stringa è un blocco immortale in `.rodata`: intestazione di 24 byte (capacità, conteggio dei riferimenti −1, lunghezza), i byte, uno zero; il valore punta dopo l'intestazione. Finora il lowering cercava nel testo di upstream l'etichetta `__s<n>` del letterale con quel valore, e rifiutava la routine se upstream non l'aveva messo nel pool.

Ora il modulo ha un pool suo (`TAsmModule.OwnString`): un'etichetta `__ms<n>` per valore, la prima volta che viene chiesto, scritto dopo tutto il testo di upstream nello stesso formato. Nessuna routine nostra nomina più `__s<n>`; il rifiuto «letterale che upstream non ha messo nel pool» non può più capitare.

**Come procede la parte 4.** Le stringhe potevano convivere con quelle di upstream perché hanno etichette nostre. Il resto dei dati no: variabili globali, `typeinfo_*`, `vtable_*`, `itab_*` hanno nomi che il runtime e le routine in assembly conoscono, e due definizioni non si collegano. Quindi: gli emettitori dei dati si scrivono uno alla volta e si verificano **confrontando il loro testo con quello di upstream**, etichetta per etichetta; lo scambio vero avviene tutto insieme nella parte 5, quando il modulo viene scritto da capo senza chiamare il generatore di upstream. Primo traguardo dello scambio: i programmi senza unit (`TObject` e le classi del programma soltanto).

Programma di prova: `ownstrings`. Catena completa verde (121 programmi).

## 78. Parte 4: i dati di classi e interfacce, scritti dalle dichiarazioni (17 dicembre 2026)

Nuova unità `mir.data.pas`: `TDataWriter` scrive, dalle sole dichiarazioni (AST e descrittori di tipo), un blocco per ogni etichetta di:

- stringhe dei nomi (`__cn_*`, comprese quelle dei metodi pubblicati e delle loro firme `__sig_*`);
- tabelle dei metodi pubblicati (`methods_*`) e degli attributi (`attrs_*`, `methattrs_*`);
- informazioni di tipo (`typeinfo_*`: nove parole per una classe, una per un'interfaccia);
- tabelle dei metodi virtuali (`vtable_*`);
- tabelle d'interfaccia (`itab_*`), liste `impllist_*`, e le tre istruzioni `itab_*_ivt<n>` che una voce nomina per arrivare a un metodo virtuale;

per le classi dichiarate (unit e programma), per `TObject` e `TCustomAttribute`, per le istanze di classi e interfacce generiche (deboli, una volta sola per modulo).

**Verifica per confronto.** `TAsmModule.DataBlock(etichetta)` estrae dal testo di upstream il blocco di un'etichetta (sezione, righe di allineamento e di visibilità, etichetta, righe indentate). `--mir-report` confronta ogni blocco scritto qui con quello di upstream e riassume: quanti uguali, quanti diversi, quante etichette di upstream nessuno scrive ancora qui, quanti blocchi nostri upstream non ha. `--mir-data` elenca le etichette e mostra le differenze. Nuovo script `tests/data.sh`: tutti i programmi di prova, le due suite e il compilatore, e pretende zero blocchi diversi e zero in più.

Risultato al primo confronto: 4856 blocchi uguali sui 121 programmi, 2880 sulla suite della libreria, 8703 su quella del compilatore, 1150 sul compilatore; nessuno diverso.

Lo scambio (usare i nostri blocchi al posto di quelli di upstream) non avviene qui: essendo identici non cambierebbe nulla. Avviene nella parte 5, quando il testo del modulo non verrà più da upstream.

## 79. Parte 4: variabili globali e costanti (17 dicembre 2026)

`TDataWriter` scrive ora anche:

- le variabili dichiarate da unit e programma (`.data`), con il valore iniziale quando ne hanno uno (record, array, insiemi, stringhe, scalari); l'etichetta è il nome dietro quello della unit, nudo per il programma e per le unit del runtime, `__pv_<nome>` per una variabile del programma che si chiama come una sua routine;
- le variabili di thread (`.tbss`, `.tdata` se inizializzate) e il nodo `_tvn_<nome>` di quelle che tengono riferimenti;
- le variabili statiche di classi e record, e quelle delle istanze generiche (deboli);
- le costanti che occupano memoria: array costanti (di blocco, di routine anche annidate, di classe e record) e gli insiemi grandi.

Un valore che nomina una stringa chiede l'etichetta a un `TDataStrings`: nel confronto è il pool di upstream; quando il modulo sarà nostro sarà il nostro.

Confronto (`tests/data.sh`): 124 programmi (i 121 di prova, le due suite, il compilatore), 19040 blocchi uguali a quelli di upstream, nessuno diverso. Le etichette di upstream che qui nessuno scrive sono solo di quattro famiglie, tutte sue: il suo pool di stringhe (`__s<n>`), le aree di lavoro del suo `main` senza frame (`_exc_frame_<n>`, `_pendrel_<n>`, `_jset_scratch_<n>`, `_sacall_<n>`) e i suoi `__DynElems_<n>`. Nessuna serve al codice generato dall'IR.

Fuori dalle routine e dai blocchi con etichetta, nel testo di upstream restano: la tabella di unwind (già riscritta da noi), le direttive di sezione, `.note.GNU-stack` e la sezione `.blaise.imports`.

## 80. Parte 5, preparazione: censimento delle routine, legature, etichette (17 dicembre 2026)

Per scrivere il modulo senza il testo di upstream bisogna sapere, senza guardarlo, tre cose che finora si leggevano da lì. Ora si calcolano dalle dichiarazioni e si confrontano con il testo:

- **quali routine esistono e come sono legate.** A ogni routine che la visita incontra, `MirHave` dice il simbolo, la legatura attesa (`.globl`, `.weak`, nessuna) e se ha posto nella tabella di unwind. Regole: metodi, istanze generiche e routine del programma sono legate; una routine dell'implementation di una unit lo è solo se l'interfaccia ne dichiara il nome; le annidate no; `.weak` per le istanze generiche e per le unit senza prefisso (runtime), `.globl` altrimenti; `_FieldCleanup_*`, `_init`/`_fini`, `main`, teardown, `_tvf_*` e `*_release` hanno ciascuno la sua. Righe del rapporto: `extra` (attesa, assente nel testo), `headd` (legata diversamente).
- **l'etichetta di una variabile.** `RuleLabel` la dà dal nome e dalla unit (`__pv_` per l'omonimia con una routine del programma, le due metà `_obj`/`_itab` di un'interfaccia, le statiche); `TAsmEnv.Checked` la confronta con quella trovata nel testo (`labeld`).
- **la tabella di un'interfaccia per una classe**: `itab_<classe>_<interfaccia>` dal tipo di destinazione (`TMirEnv.ItabFor`), invece di cercare l'unico `itab_` nominato dal corpo di upstream.

Inoltre `main` decide la chiamata a `_UnwindInit` da `GNoUnwindTables` e quella a `_LeakTrackerEnable` dalle opzioni, non più dal testo.

`tests/data.sh` ora esige anche: nessuna routine legata diversamente, nessuna attesa e assente, nessuna etichetta diversa. Su 124 programmi: 35483 routine legate come le lega upstream, 8572 etichette di variabile date dalla regola come nel testo; zero differenze.

## 81. Parte 5: il modulo scritto senza il generatore di upstream (17 dicembre 2026)

Nuova opzione `--mir-own`. Con essa il driver **non chiama il backend di upstream**: né `CreateCodeGen`, né `AppendUnit`/`AppendProgram`/`Generate`. Di upstream restano, usati come libreria: lexer, parser, analisi semantica, caricamento delle unit, e il passo finale di assemblaggio e link (parti 6 e 7).

Come è fatto:

- `TAsmModule.CreateOwn`: un modulo senza testo di partenza. Le routine si dichiarano (`Declare`: simbolo, legatura, posto nella tabella di unwind), poi ricevono il corpo; i dati si aggiungono a blocchi (`AddData`); gli import con `AddImport`.
- la visita del programma gira due volte: la prima dichiara ogni routine (`MirDeclaring`), così un corpo può nominare una routine che viene dopo; la seconda fa i corpi. È la stessa visita del confronto di §80, quindi le routine sono per costruzione quelle che upstream avrebbe scritto.
- i dati sono i blocchi di `TDataWriter` (§77–§79), le stringhe il pool proprio (`__ms<n>`), la tabella di unwind è scritta da `mir.unwind` con ancora ed estensione proprie (`.Lmir_text_lo`/`.Lmir_text_hi`), la sezione `.blaise.imports` viene dalle dichiarazioni `external` con libreria.
- le routine scritte in assembly (`assembler; nostackframe`) sono il testo dei loro `TAsmStmt`, copiato com'è.
- le etichette di variabili e tabelle di interfaccia vengono dalle regole di §80, non dal testo.

Se una routine è rifiutata dal lowering, `--mir-own` si ferma e la nomina: non c'è più un corpo di upstream a cui ricadere. Limiti dichiarati: solo x86-64, niente informazioni di debug (OPDF).

Verifiche:

- `tests/own.sh` (nuovo): ogni programma di prova costruito così stampa, alloca e libera come la build di upstream (117 programmi; 5 hanno ancora una routine rifiutata, elencati per nome nello script, che fallisce se la lista cambia); il modulo non contiene etichette del backend di upstream; **il compilatore costruito così ricompila il compilatore identico, byte per byte, a quello di upstream**.
- `tests/suite.sh --own`: le due suite di upstream costruite così riportano gli stessi esiti (libreria: OK 1210 test, 12 ignorati; compilatore: 6369 test, lo stesso unico fallimento).
- `tests/data.sh`: in più, le routine in assembly sono copiate come le copia upstream (73 nel nuovo programma di prova `asmproc`, che usa `Sync.Atomics`); la sezione degli import è stata confrontata a mano su tre programmi (uguale).
- lowering: assegnazione a un'interfaccia e a una closure di thread, variabili statiche lette e scritte per nome di classe, array statico come deposito: `threadfini`, `output`, `genstatics` non hanno più routine rifiutate.

Catena completa verde: 122 programmi, compilatore 4375 routine dall'IR e 0 tenute, suite e carichi di lavoro come prima.

## 82. Temporanei tenuti fino a fine istruzione: la regola di upstream, e zero rifiuti nei programmi di prova (17 dicembre 2026)

Costruendo i programmi in modalità propria sono rimasti cinque rifiuti, due dei quali («salto fuori da un'istruzione che tiene un record») erano lì apposta: upstream perde un riferimento e l'IR non sapeva riprodurlo. Studiandoli sono emerse **tre differenze dal comportamento di upstream già presenti nel codice consegnato**, che le prove non coprivano. Tutte e tre nello stesso senso: l'IR rilasciava ciò che upstream perde.

### La regola (letta in `blaise.codegen.native.x86_64.pas`)

Un temporaneo letto «attraverso» un valore posseduto (`Mk().Nome`, `Fa().Campo` di un record) è tenuto in uno slot `_pendrel_N` e rilasciato alla fine dell'istruzione (`FlushNativePendingReleases` in `EmitStmt`). Per la condizione di `if`, `while`, `repeat`:

- se `ExprMayDeferTransientBase(condizione)` è vero, il rilascio avviene prima del salto (`EmitCondBranchFlushed`);
- altrimenti — e il predicato è falso per forme comuni come `Length(Mk().Nome) > 1` — il rilascio resta **alla fine testuale dell'intera istruzione**. Conseguenze: un ciclo riscrive lo slot a ogni giro senza rilasciare (perde un riferimento per giro, tranne l'ultimo); `Break` arriva alla fine del ciclo e rilascia; `Continue`, `Exit` e un salto fuori da un `if` non ci arrivano e perdono.
- lo srotolamento di upstream rilascia lo slot solo se il punto dell'errore sta **nel testo** fra dove lo slot è scritto e dove è rilasciato. Il corpo di un ciclo è scritto prima della condizione, quindi un errore nel corpo perde il temporaneo. E un'istruzione `raise` (`UnwPendCloseAll`) chiude tutti gli intervalli aperti segnandoli come «niente da rilasciare»: se in un ramo di un `if` che tiene un temporaneo c'è scritto un `raise`, lo srotolamento non lo rilascia mai, ovunque avvenga l'errore.
- per un campo letto da un record restituito da una chiamata (`EmitRecCallBufFieldReadCleanup`): il valore è preso con un riferimento proprio, il record rilascia subito i suoi campi, e quel riferimento è il temporaneo di cui sopra.

### Come è riprodotta

- `DeferHeld`/`EndDeferred` (`mir.lower.stmt`): chiamano lo stesso predicato di upstream (è esportato da `blaise.codegen`) e, quando è falso, lasciano i temporanei della condizione fino al blocco finale dell'istruzione; `FHeldBase` impedisce alle istruzioni interne di rilasciarli.
- lo slot dei temporanei è nella tabella di unwind (sempre attivo). Dove lo srotolamento di upstream non rilascerebbe, il valore sta in uno slot che la tabella non elenca (`NewPlainHold`, azzerato all'ingresso con `TMirBuilder.ClearAtEntry`): per un ciclo vi passa appena la condizione è nota; per un `if` con un `raise` scritto nei rami (`HoldsLost`) vi nasce.
- `AbandonHeld` svuota gli slot senza rilasciare a `Exit`, `Break`, `Continue`.
- la lettura di un campo da un record restituito segue la sequenza di upstream; con ciò il vecchio rifiuto sui salti non scatta più per questa forma.

### Le altre due differenze trovate

- `Chiamata().CampoStringa[i]`: upstream non rilascia mai l'oggetto restituito. Ora neanche l'IR.
- `(S + 'z')[F()]` (indice con chiamata, stringa fatta sul posto): upstream non rilascia la stringa. Ora neanche l'IR (prima la routine era rifiutata).

### Altri rami

- `for X in Lista` con enumeratore che restituisce un `Pointer` e variabile oggetto (`TObjectList`): scrittura diretta, senza contare il riferimento, come upstream;
- `for-in` nel corpo del programma verso una variabile record di modulo, con l'enumeratore in `__forin_N`;
- carattere di un campo stringa con indice che chiama (`Obj.Testo[Obj.Next()]`): la stringa è letta prima dell'indice e non trattenuta, come upstream;
- uno slot temporaneo di tipo array dinamico non viene più riusato come slot di oggetto (la tabella di unwind registra un tipo per slot).

### Verifica

Programmi nuovi: `holdends` (18 casi con oggetti: cicli, salti, eccezioni nei rami, `raise` scritto prima/dopo/altrove), `holdrecs` (gli stessi con record), `forinobj`, `charcalls`. Ogni caso è stato prima misurato su upstream (allocazioni e rilasci) e l'IR dà gli stessi numeri, perdite comprese. `tests/own.sh`: tutti i programmi di prova si costruiscono senza il generatore di upstream, nessuna routine rifiutata.

### Differenza aperta, non corretta

Quando una **routine di runtime solleva un'eccezione** mentre il chiamante le passa una stringa temporanea (`StrToInt(F())`, `WriteFile(Percorso, F())`), upstream perde la stringa e l'IR la rilascia tramite la tabella di unwind. In `EmitBuiltinStrCall2` solo il primo argomento ha un intervallo di unwind; in `EmitBuiltinStrCall1` nessuno. Misurato: `WriteFile('/inesistente/f', F())` 12 allocazioni / 9 rilasci in upstream, 12 / 10 con l'IR; lo stesso scarto di uno per `StrToInt(F())`. Si vede anche nel compilatore: compilando verso un percorso non scrivibile, quello costruito dall'IR libera un blocco grande in più (491 contro 490). Per allinearlo serve un censimento degli emettitori delle funzioni di runtime di upstream (una decina di punti): da fare come incremento a sé. Fino ad allora l'IR, **solo su questi percorsi d'errore**, perde meno di upstream.

## 83. Parte 6: il codificatore x86-64 e lo scrittore di oggetti propri (17 dicembre 2026)

Due unit nuove, che non usano nulla del backend di upstream:

- `mir.encode.x86_64` — l'assemblatore: dal testo del modulo (sintassi AT&T: ciò che scrivono l'emettitore dell'IR, lo scrittore dei dati e le routine in assembly della libreria) a un oggetto. Tabella dei mnemonici (169 nomi in 24 famiglie), lettura degli operandi, direttive dei dati, etichette e riferimenti.
- `mir.obj` — l'oggetto: sezioni, simboli, rilocazioni, e il file ELF rilocabile che li contiene.

Scelte:

- **una sola passata.** Nessuna istruzione cambia dimensione (salti e chiamate hanno sempre lo spostamento a 32 bit, come in upstream), quindi basta annotare ogni riferimento a un'etichetta e sistemarlo alla fine: dentro la stessa sezione lo spostamento è scritto sul posto, altrimenti resta una rilocazione per il linker. Upstream fa due passate sull'intero testo.
- **stessa codifica di upstream, verificata e non presunta.** Per ogni forma: la stessa scelta fra immediato corto e lungo, gli stessi prefissi, lo stesso ordine di simboli e rilocazioni, lo stesso layout del file. Così il confronto è il più severo possibile: i due file oggetto devono essere **gli stessi byte**.
- **ciò che non è conosciuto è un errore con il numero di riga**, mai una codifica tentata. Dove l'assemblatore di upstream accetta in silenzio qualcosa di dubbio (un operando in più ignorato, un numero mancante letto come zero, `imulq $n, %a, %b` codificato come se i due registri fossero lo stesso) questo rifiuta.

Opzioni nuove del driver: `--mir-check-asm` (assembla il modulo con entrambi gli assemblatori e fallisce se gli oggetti differiscono, lasciandoli su disco) e `--mir-assemble <file.s>` (lo stesso per un testo qualsiasi).

Nota: `asm` è una parola riservata e non può comparire nel nome di una unit; da qui `mir.encode`.

### Verifica (`tests/encode.sh`, nuovo)

Oggetto identico byte per byte a quello dell'assemblatore di upstream per:

- i 126 programmi di prova, modulo scritto senza il generatore di upstream;
- il compilatore: 15,2 MB di oggetto col modulo proprio, 12,2 MB col testo di upstream (che usa forme diverse dalle nostre);
- i test della libreria standard (11,1 MB; portano le routine vettoriali, AES, CRC-32C, `pclmulqdq`);
- i test del compilatore (33,4 MB col modulo proprio, 27,7 MB col testo di upstream) — misurati a mano, non nello script per durata;
- un testo scritto apposta con 70 forme di istruzione (registri alti, byte bassi `sil`/`dil`, indice e scala, TLS, `lock`, mnemonici senza suffisso, salti indiretti) e tutte le direttive dei dati.

Nove testi sbagliati sono rifiutati con il messaggio atteso.

Al primo confronto i tre programmi provati erano già identici; le sole aggiunte successive sono state `.float` e le istruzioni delle routine crittografiche.

### Cosa resta di upstream nel percorso `--mir-own`

L'oggetto del modulo è ancora scritto, nel percorso normale, dall'assemblatore di upstream (ora dimostrato equivalente); il collegamento e gli oggetti del runtime sono di upstream. Sono la parte 7.

## 84. Parte 7a: il linker proprio (17 dicembre 2026)

Unit nuova: `mir.link.elf` (circa 900 righe). Da oggetti rilocabili (quello del modulo e quelli del runtime) a un eseguibile ELF che sta in piedi da solo: indirizzo fisso (`0x400000`), nessun caricatore dinamico, nessuna libreria C. È il caso che upstream chiama "statico" ed è il suo predefinito per un programma che non lega librerie C.

Che cosa fa, nell'ordine:

1. legge ogni oggetto (intestazioni delle sezioni, simboli, rilocazioni);
2. unisce le sezioni dello stesso nome nell'ordine degli oggetti, rispettando l'allineamento di ogni contributo;
3. dispone le sezioni: codice e dati di sola lettura in un primo tratto insieme alle intestazioni, poi su una pagina nuova i dati scritti, l'immagine dei dati di thread (`.tdata`, `.tbss`) e i dati a zero;
4. costruisce la tabella dei simboli globali (la prima definizione forte, o la prima debole se non ce n'è una forte) e aggiunge quelli che dà il linker (`_end`, `__bss_start`, e `__start_X`/`__stop_X` per ogni sezione dal nome valido come identificatore: le tabelle di unwind si trovano così);
5. applica le rilocazioni (relative al contatore, assolute a 32 e 64 bit, spostamento dal puntatore di thread);
6. scrive il file: intestazioni, sezioni, tabella dei simboli per gli strumenti, intestazioni delle sezioni.

Il layout è quello del linker di upstream (`blaise.linker.elf`, modalità statica), letto prima di scrivere: così il confronto è di nuovo **byte per byte**, sugli stessi oggetti in ingresso.

Opzioni nuove del driver: `--mir-check-link` (collega anche con il linker di upstream e fallisce se i due eseguibili differiscono, lasciandoli su disco), `--mir-link <programma> <oggetto>...` (lo stesso per oggetti qualsiasi), e `--mir-assemble <file.s> <file.o>` che ora può anche scrivere l'oggetto.

Con `--mir-own` il programma è ora collegato qui. Restano al linker di upstream, con un messaggio esplicito, i programmi che non possono stare in piedi da soli: quelli che legano una libreria C (`{$linklib}`), quelli che chiedono un simbolo che il runtime non definisce, e la modalità `--debug` (che upstream collega dinamicamente). Il collegamento dinamico è la parte 7d.

Al primo confronto l'eseguibile di `shapes` (422.248 byte) era già identico a quello di upstream.

## 85. Parte 7b: il runtime compilato da blaise-mir (17 dicembre 2026)

Ogni programma si collega con una ventina di unit del runtime (`runtime.*`, `rtl.platform.*`: memoria, stringhe, eccezioni, conteggio dei riferimenti, chiamate di sistema, punto d'ingresso). Finora gli oggetti di queste unit li produceva il binario di upstream, richiamato da noi. Ora li produce blaise-mir: lowering, emettitore, assemblatore e scrittore di oggetti propri.

### La modalità "una unit" (`--mir-unit`)

Il sorgente è una unit; se ne scrive l'oggetto e non si collega nulla. La unit è raggiunta come unica unit di un programma vuoto, così l'analisi è esattamente quella che ricevono le unit di un programma; poi si scrive **solo ciò che è suo**: le sue routine, i suoi dati, il suo inizio e la sua fine. Le unit che usa sono oggetti a sé e si incontrano al collegamento: i loro dati vengono disposti solo per conoscerne le etichette, senza scriverli e senza mettere le loro stringhe nel pool. Non si scrivono `main`, lo smontaggio del programma e le tabelle di `TObject` e `TCustomAttribute`, che appartengono al programma.

Non si passa dal meccanismo di upstream per la compilazione separata (interfacce `.bif` incorporate negli oggetti, cache delle unit): le dipendenze sono sempre rilette dal sorgente. Per il runtime, una ventina di unit piccole, costa meno di un secondo in tutto.

### La cache degli oggetti

`OwnRuntime` nel driver: l'elenco delle unit è quello di upstream (`BuildRTLUnitList`, usato come libreria), gli oggetti stanno in `<cartella del compilatore>/rtl/mir/<target>-<identità>-<impronta dei sorgenti>/`, separati da quelli di upstream che le altre modalità continuano a usare. Un oggetto più vecchio del compilatore o dei sorgenti viene rifatto. Ogni oggetto è costruito in una cartella del processo e spostato al suo posto intero, così più compilatori in parallelo non leggono mai un file a metà.

### Che cosa mancava

- **Lowering**, tre forme che compaiono solo nel runtime (12 routine rifiutate su circa 700):
  - una stringa restituita da una chiamata, o appena costruita, presa come indirizzo nudo (`Pointer(F())`): upstream non la rilascia mai, e nemmeno noi;
  - l'indirizzo di una variabile di thread e quello di una variabile stringa del frame (`@Result`);
  - `Inc`/`Dec` di una variabile di thread.
- **Codificatore**: `endbr64` e le istruzioni AVX2 della routine UTF-8 (prefisso VEX a due e tre byte, registri `ymm`), 16 mnemonici.
- **Una regola sbagliata**: l'inizio di una unit (`<unit>_init`) è sempre un simbolo forte; noi lo scrivevamo debole per le unit dai nomi non decorati. Non si era mai visto perché nessun programma di prova compila una unit del runtime dentro di sé.

### Verifica

`tests/link.sh` (nuovo):

- 128 programmi di prova collegati qui col runtime compilato qui: il linker scrive gli stessi byte di quello di upstream dagli stessi oggetti, e i programmi stampano ciò che stampano le build di upstream;
- gli oggetti del runtime (25) definiscono gli stessi simboli globali di quelli di upstream, con lo stesso legame, e non hanno bisogno di nulla in più;
- il compilatore, generato, assemblato e collegato qui sul runtime compilato qui (7.825.000 byte), ricompila il compilatore di upstream identico byte per byte;
- oggetti scritti a mano (dati di thread, sezioni senza byte, definizione debole e forte dello stesso nome in entrambi gli ordini, limiti di sezione dati dal linker) si collegano come li collega upstream; un simbolo non definito, un ingresso mancante e un file che non è un oggetto sono rifiutati.

`tests/encode.sh` in più: le 27 unit del runtime per Linux, ciascuna scritta qui da sola, hanno l'oggetto identico a quello dell'assemblatore di upstream; 86 forme nel testo di prova (AVX compreso); 10 testi rifiutati.

Due programmi nuovi in `tests/check.sh`: `threadplaces`, `strpointers` (stessa uscita e stessi conteggi di heap di upstream).

Differenze osservate e lasciate: i nostri oggetti del runtime non fanno riferimento a `_DivByZero` e `_OrdAt` dove quelli di upstream sì (l'IR non chiama il controllo quando il divisore è una costante non nulla, e legge il carattere di una stringa sul posto), come già nei moduli dei programmi.

Una trappola del test, non del prodotto: le build di riferimento di upstream lanciate in parallelo nella stessa cartella si disturbano (la compilazione incrementale scrive lì gli oggetti delle unit); vanno fatte con `--no-incremental`, come negli altri script.

### Cosa resta di upstream nel percorso `--mir-own`

Per un programma che sta in piedi da solo su Linux x86-64: l'analisi lessicale e sintattica, l'analisi semantica, il caricamento delle unit, e i **sorgenti** del runtime e della libreria standard. Nessun codice, nessun dato, nessun oggetto e nessun collegamento vengono da upstream.

Restano fuori, e vanno ancora al linker e agli oggetti di upstream: i programmi che legano librerie C (collegamento dinamico, parte 7d) e le informazioni di debug.

## 86. Parte 8: blaise-mir compila sé stesso (17 dicembre 2026)

Nessuna modifica al codice: con il linker e il runtime propri (§84, §85) l'auto-compilazione è riuscita al primo tentativo.

`target/blaise-mir` (costruito dal compilatore di upstream) compila `BlaiseMir.pas` con `--mir-own`; il risultato, la seconda generazione, compila di nuovo `BlaiseMir.pas`; la terza generazione è **lo stesso file** della seconda (9.425.288 byte), e così la quarta. Da quel punto nessun binario di upstream è necessario: il compilatore si rigenera da solo, a partire dai sorgenti (i propri, e quelli di upstream per analisi, runtime e libreria standard).

### Verifica (`tests/selfhost.sh`, nuovo)

Con `$BLAISE_MIR_UPSTREAM` che non indica nulla:

- seconda e terza generazione identiche byte per byte;
- i 25 oggetti del runtime compilati dal compilatore auto-costruito sono gli stessi byte di quelli compilati da `target/blaise-mir`;
- i 128 programmi di prova costruiti dal compilatore auto-costruito sono gli stessi eseguibili che costruisce `target/blaise-mir`;
- il compilatore di upstream costruito dal compilatore auto-costruito ricompila sé stesso identico al binario di upstream.

Il compilatore auto-costruito è più grande di quello costruito da upstream (9,4 MB contro 8,4 MB): è il codice dell'IR, che oggi è più lungo di quello di upstream, come già misurato per i moduli dei programmi.

### Stato del livello B

Per un programma che sta in piedi da solo su Linux x86-64, compilatore compreso, upstream non genera codice né dati, non assembla e non collega; di upstream restano, usati come libreria e mai modificati, lexer, parser, analisi semantica, caricamento delle unit, e i sorgenti di runtime e libreria standard. Upstream resta l'oracolo dei test.

Manca il collegamento dinamico (programmi che legano librerie C, modalità `--debug`): parte 7d.

## 87. Parte 7d: collegamento dinamico proprio (17 dicembre 2026)

Un programma che lega librerie C, o che usa un simbolo C che il runtime non definisce, o costruito con `--dynamic`, non passa più dal linker di upstream: `mir.link.elf` scrive anche l'eseguibile che il loader completa (PIE, base zero), byte per byte quello che scrive il linker di upstream dagli stessi oggetti.

### Cosa c'è

- `TMirLinker.SetDynamic`, `NeedLibrary`. La disposizione ricalca `LayoutDynamic` di upstream: intestazioni (11 program header), `.interp`, `.hash` (tabella System V, un bucket per simbolo importato), `.dynsym`, `.dynstr`, `.rela.dyn` (spazio riservato per ogni rilocazione assoluta a 64 bit), `.rela.plt`, dati in sola lettura; codice e `.plt`; `.init_array`, `.fini_array`, `.dynamic`, `.got` (protetti dopo il caricamento: tutto è legato al caricamento, `DF_BIND_NOW`); dati scrivibili, immagine dei thread, dati azzerati.
- Ogni simbolo non debole che nessun oggetto definisce diventa una routine di libreria con il suo stub nella `.plt`; ogni indirizzo assoluto scritto nei dati è elencato come `R_X86_64_RELATIVE`.
- `mir.link.libs` (nuovo): dal nome breve della libreria (`m`, `pthread`) al nome che il loader deve cercare, letto dal `DT_SONAME` del file trovato nelle directory di ricerca (`--lib-path`, `LD_LIBRARY_PATH`, `LIBRARY_PATH`, quelle di sistema), seguendo gli script del linker; se il file non c'è vale il nome atteso, come in upstream.
- `LinkHere` segue la politica di upstream: statico se può; dinamico se il programma lega librerie (con la stessa nota di upstream su stderr), se restano simboli C non risolti (secondo tentativo, con la nota), o con `--dynamic`. Il runtime del profilo dinamico (`runtime.start.linux`, `runtime.errno.linux`, ...) è compilato da blaise-mir come quello statico, in una sua directory di cache.
- Nuove opzioni del driver: `--static`, `--dynamic`, `--lib-path` / `-Fl`.

Restano a upstream, che li segnala: `--static` su un programma che lega librerie, e un simbolo del compilatore (`typeinfo_`, `vtable_`, ...) che nessuno definisce.

### Non fatto

- Le rilocazioni attraverso la GOT (`GOTPCREL`): né il codice dell'IR né il runtime le usano; un oggetto che le contiene è rifiutato.
- I simboli esportati al loader (`CrtExports`): servono solo su FreeBSD.
- blaise-mir non ha la modalità `--debug` (informazioni di debug OPDF, rapporto sulle perdite): è fuori da questo incremento.

### Verifica (`tests/link.sh`)

- i 128 programmi collegati una seconda volta con `--dynamic`: immagine identica a quella del linker di upstream, stessa uscita delle build di upstream;
- due programmi che legano la libreria C (per nome nudo, e nominando `c` e `m`): immagine identica, stessa uscita, stessa nota, stesse librerie chieste al loader della build di upstream; `--static` su uno dei due è rifiutato;
- i test della libreria standard (legano `dl` e `pthread`): immagine identica, 6.706.288 byte, e passano (1210 test);
- gli oggetti del runtime, ora 27 (i due profili), definiscono ciò che definiscono quelli di upstream;
- `tests/selfhost.sh`: i 44 oggetti del runtime nei due profili (25 + 19) e un programma collegato per il loader sono gli stessi byte dal compilatore auto-costruito e da `target/blaise-mir`.

Con questo, su Linux x86-64 nessun programma dei test passa più dal generatore, dall'assemblatore, dal linker o dagli oggetti di upstream.
