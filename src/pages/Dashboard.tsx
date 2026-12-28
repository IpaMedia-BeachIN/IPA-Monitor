import { Link } from "react-router-dom";
import { Stato } from "../components/Stato";
import {
  type App,
  type Controllo,
  type Livello,
  areaControllo,
  caricaApp,
  caricaUltimo,
  descriviProblema,
  livelloControllo,
  logoApp,
  peggiore,
  problemaBreve,
  quando,
  quandoBreve,
  useDati,
} from "../dati";
import { riassumi } from "../riassunto";
import { PRODOTTI, demoAttiva } from "../demo";

export function Dashboard() {
  const { dati, errore } = useDati(() => Promise.all([caricaApp(), caricaUltimo()]));

  if (errore) return <p className="errore">Impossibile leggere i dati: {errore}</p>;
  if (!dati) return <p className="muto">Caricamento…</p>;
  const [app, controlli] = dati;
  if (!app.length) return <p className="muto">Nessuna app configurata (o utente non autorizzato).</p>;

  return (
    <>
      <h1>Dashboard</h1>
      {demoAttiva() ? (
        PRODOTTI.map((p) => {
          const clienti = app.filter((a) => a.prodotto === p);
          return (
            <section key={p} className="prodotto">
              <div className="prodotto-testa">
                <h2>{p}</h2>
                <span className="muto piccolo">{clienti.length === 1 ? "1 cliente" : `${clienti.length} clienti`}</span>
                <Stato livello={peggiore(clienti.map((a) => riassumi(controlli.filter((c) => c.app_id === a.id)).livello))} />
              </div>
              <Griglia app={clienti} controlli={controlli} />
            </section>
          );
        })
      ) : (
        <Griglia app={app} controlli={controlli} />
      )}
    </>
  );
}

function Griglia({ app, controlli }: { app: App[]; controlli: Controllo[] }) {
  return (
    <div className="griglia">
      {app.map((a) => (
        <Card key={a.id} app={a} controlli={controlli.filter((c) => c.app_id === a.id)} />
      ))}
    </div>
  );
}

function Card({ app, controlli }: { app: App; controlli: Controllo[] }) {
  const r = riassumi(controlli);
  const online = r.siti.filter((s) => s.ok).length;
  const ultimoDeploy = r.workflow
    .filter((w) => /deploy/i.test(w.oggetto))
    .sort((a, b) => String(b.dati?.il).localeCompare(String(a.dati?.il)))[0];
  const logo = logoApp(app);
  const primo = r.problemi[0];
  const nProblemi = r.problemi.length;

  return (
    <Link to={`/progetto/${app.id}`} className="card">
      <div className="card-testa">
        <div className="card-nome">
          {logo ? <img className="logo-cliente" src={logo} alt="" /> : <span className="logo-cliente logo-iniziale">{app.nome[0]}</span>}
          <div>
            <h2>{app.nome}</h2>
            {app.citta && <span className="muto piccolo">{app.citta}</span>}
          </div>
        </div>
        <Stato livello={r.livello} />
      </div>

      <ul className="indicatori">
        <Indicatore
          nome="Web"
          livello={r.siti.length ? peggiore(r.siti.map(livelloControllo)) : "assente"}
          valore={r.siti.length ? `${online}/${r.siti.length}` : "—"}
        />
        <Indicatore
          nome="Database"
          livello={r.salute || r.metriche ? r.database : "assente"}
          valore={!(r.salute || r.metriche) ? "—" : r.database === "ok" ? "OK" : r.database === "critico" ? "KO" : "Avviso"}
        />
        <Indicatore
          nome="Deploy"
          livello={ultimoDeploy ? livelloControllo(ultimoDeploy) : "assente"}
          valore={ultimoDeploy ? quandoBreve(ultimoDeploy.dati?.il) : "—"}
        />
        <Indicatore nome="PR" livello="neutro" valore={r.pr ? String(r.pr.totale) : "—"} />
      </ul>

      <div className="card-piede piccolo">
        {primo ? (
          <span className={`card-problemi problema-${livelloControllo(primo)}`} title={descriviProblema(primo)}>
            {nProblemi === 1 ? "1 problema" : `${nProblemi} problemi`} · {areaControllo(primo)}: {problemaBreve(primo)}
          </span>
        ) : (
          <span className="muto">{r.datiVecchi ? "⚠ Raccolta ferma" : "Nessun problema"}</span>
        )}
        <span className="muto card-ora">{quando(r.aggiornato)}</span>
      </div>
    </Link>
  );
}

function Indicatore({ nome, livello, valore }: { nome: string; livello: Livello | "neutro"; valore: string }) {
  return (
    <li className={`indicatore indicatore-${livello}`}>
      <span className="indicatore-nome">{nome}</span>
      <span className="indicatore-valore">{valore}</span>
    </li>
  );
}
