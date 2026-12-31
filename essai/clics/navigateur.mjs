// Ouvre le navigateur des bancs (clics.mjs, debordement.mjs) et attend sa page. Sur les machines de GitHub, le premier
// démarrage reste parfois muet : on relance avec un profil neuf, et si rien ne vient, l'erreur dit ce qu'il a écrit.
import { spawn } from "node:child_process";
import { closeSync, mkdirSync, openSync, readFileSync } from "node:fs";
import { join } from "node:path";

const pause = (ms) => new Promise((r) => setTimeout(r, ms));
const ESSAIS = 3, ATTENTE_MS = 30000;

export async function ouvrir(binaire, options, profil, port) {
  const constats = [];
  for (let essai = 0; essai < ESSAIS; essai++) {
    const dossier = join(profil, `essai-${essai}`), journal = join(profil, `essai-${essai}.log`), p = port + essai * 500;
    mkdirSync(dossier, { recursive: true });
    const sortie = openSync(journal, "w");
    const nav = spawn(binaire, [...options, `--user-data-dir=${dossier}`, `--remote-debugging-port=${p}`, "about:blank"], { stdio: ["ignore", "ignore", sortie] });
    closeSync(sortie);
    let arret = "";
    nav.on("exit", (code, signal) => { arret = `arrêté (code ${code}, signal ${signal})`; });
    nav.on("error", (e) => { arret = String(e); });
    let vu = "aucune réponse";
    for (const fin = Date.now() + ATTENTE_MS; Date.now() < fin && !arret;) {
      try {
        const cibles = await (await fetch(`http://127.0.0.1:${p}/json`, { signal: AbortSignal.timeout(5000) })).json();
        const page = cibles.find((c) => c.type === "page");
        if (page) return { nav, page };
        vu = `répond sans page (${cibles.map((c) => c.type).join(", ") || "aucune cible"})`;
      } catch { /* pas encore à l'écoute */ }
      await pause(200);
    }
    nav.kill("SIGKILL");
    constats.push(`essai ${essai + 1} : ${arret || vu} ; ${readFileSync(journal, "utf8").trim().slice(-600) || "rien d'écrit"}`);
  }
  throw new Error(`navigateur injoignable\n${constats.join("\n")}`);
}
