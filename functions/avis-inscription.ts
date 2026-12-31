// Talk International : fonction « avis-inscription » (Supabase Edge Function)
// Prévient l'administrateur par e-mail : nouvel élève, nouveau prof, nouvelle école, dossier de prof à valider. Un seul e-mail par passage, même pour plusieurs inscriptions.
// Appelée chaque minute par la tâche planifiée « talk-avis-inscription » (sql/avis-inscription.sql). Elle ne reçoit et ne renvoie aucune donnée personnelle.
// Utilise les secrets déjà en place : BREVO_API_KEY, MAIL_FROM et SITE_URL (facultatif).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BREVO = Deno.env.get("BREVO_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "";
const SITE = Deno.env.get("SITE_URL") ?? "https://talk-international.com/";
const esc = (x: unknown) => String(x ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
type Ligne = { cle: string; genre: string; nom: string; email: string; detail: string; quand: string };
const TITRE: Record<string, string> = { eleve: "Nouvel élève", prof: "Nouveau prof", ecole: "Nouvelle école", dossier: "Dossier de prof à valider" };

Deno.serve(async () => {
  if (!BREVO || !MAIL_FROM) return json({ configure: false });
  // la base réserve les lignes en les donnant : deux passages en même temps ne peuvent pas prévenir deux fois
  const { data, error } = await db.rpc("inscriptions_a_annoncer");
  if (error) return json({ erreur: "lecture" }, 500);
  const L = (data?.lignes ?? []) as Ligne[], A = (data?.admins ?? []) as string[];
  if (!L.length) return json({ envoyes: 0, erreurs: 0 });
  try {
    if (!A.length) throw new Error("aucun administrateur");
    const heure = (x: string) => new Date(x).toLocaleString("fr-FR", { timeZone: "Europe/Paris", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit" });
    const sujet = L.length === 1 ? `${TITRE[L[0].genre]} : ${L[0].nom}` : `${L.length} nouveautés sur Talk International`;
    const lien = SITE + "#admin", valider = L.some((x) => x.genre === "dossier");
    const suite = valider ? "Ouvrez l'administration, onglet « Validation des profs », pour regarder le dossier." : "Vous n'avez rien à faire.";
    const texte = L.map((x) => `${TITRE[x.genre]} : ${x.nom}\n${x.email}${x.detail ? "\n" + x.detail : ""}\n${heure(x.quand)}`).join("\n\n") + `\n\n${suite}\n${lien}`;
    const html = `<div style="background:#f3f6f5;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:520px;margin:auto;background:#fff;border-radius:24px;padding:32px;font-size:16px;line-height:1.5"><p style="margin:0 0 20px;font-size:20px;font-weight:bold">Talk International</p>${L.map((x) => `<div style="background:#f3f6f5;border-radius:16px;padding:16px 18px;margin-bottom:12px"><b>${esc(TITRE[x.genre])} : ${esc(x.nom)}</b><br>${esc(x.email)}${x.detail ? "<br>" + esc(x.detail) : ""}<br><span style="color:#52625f;font-size:14px">${esc(heure(x.quand))}</span></div>`).join("")}<p>${esc(suite)}</p><p style="margin:20px 0 0"><a href="${esc(lien)}" style="display:inline-block;background:#0f3d3e;color:#fff;padding:14px 26px;border-radius:28px;text-decoration:none;font-weight:bold">Ouvrir l'administration</a></p></div></div>`;
    const rep = await fetch("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: { "api-key": BREVO, "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({ sender: { name: "Talk International", email: MAIL_FROM }, to: A.map((email) => ({ email })), subject: sujet, htmlContent: html, textContent: texte }),
    });
    if (!rep.ok) throw new Error("Brevo " + rep.status);
    return json({ envoyes: L.length, erreurs: 0 });
  } catch (e) {
    console.error("Avis d'inscription", (e as Error).message);
    await db.from("avis_inscription").update({ mail_le: null }).in("cle", L.map((x) => x.cle));
    return json({ envoyes: 0, erreurs: L.length });
  }
});
