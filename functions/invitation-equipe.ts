// Talk International : fonction « invitation-equipe » (Supabase Edge Function)
// Envoie à un collaborateur son invitation à l'administration. Un seul e-mail par demande, 5 essais au plus.
// Appelée chaque minute par la tâche planifiée « talk-invitations-equipe » (sql/invitations-equipe.sql). Elle ne reçoit et ne renvoie aucune donnée personnelle.
// Utilise les secrets déjà en place : BREVO_API_KEY, MAIL_FROM et SITE_URL (facultatif).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BREVO = Deno.env.get("BREVO_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "";
const SITE = Deno.env.get("SITE_URL") ?? "https://talk-international.com/";
const esc = (x: unknown) => String(x ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
type Ligne = { email: string; prenom: string; essais: number };

Deno.serve(async () => {
  if (!BREVO || !MAIL_FROM) return json({ configure: false });
  const { data, error } = await db.rpc("equipe_a_envoyer");
  if (error) return json({ erreur: "lecture" }, 500);
  let envoyes = 0, erreurs = 0;
  for (const c of (data ?? []) as Ligne[]) {
    // on réserve l'envoi avant d'envoyer, pour ne jamais l'envoyer en double
    const { data: pris } = await db.from("collaborateurs").update({ mail_le: new Date().toISOString(), essais: c.essais + 1 }).eq("email", c.email).is("mail_le", null).is("actif_le", null).select("email");
    if (!pris?.length) continue;
    const lien = SITE + "#equipe", bonjour = `Bonjour ${c.prenom},`, intro = "Vous êtes invité à rejoindre l'équipe qui gère Talk International.";
    const etapes = [
      `Ouvrez le lien et créez votre mot de passe avec cette adresse : ${c.email}`,
      "Confirmez votre adresse avec l'e-mail que vous recevrez ensuite.",
      "Connectez-vous, puis scannez le code QR avec une appli comme Google Authenticator.",
    ];
    const fin = "Vous ne connaissez pas Talk International ? Ne tenez pas compte de ce message : aucun compte n'a été créé.";
    const texte = `${bonjour}\n\n${intro}\n\n${lien}\n\n${etapes.map((x, i) => (i + 1) + ". " + x).join("\n")}\n\nL'équipe Talk International\n\n${fin}`;
    const html = `<div style="background:#f3f6f5;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:520px;margin:auto;background:#fff;border-radius:24px;padding:32px;font-size:16px;line-height:1.5"><p style="margin:0 0 24px;font-size:20px;font-weight:bold">Talk International</p><p>${esc(bonjour)}</p><p>${esc(intro)}</p><p style="margin:24px 0"><a href="${esc(lien)}" style="display:inline-block;background:#0f3d3e;color:#fff;padding:14px 26px;border-radius:28px;text-decoration:none;font-weight:bold">Créer mon accès</a></p><ol style="padding-left:20px">${etapes.map((x) => `<li style="margin-bottom:8px">${esc(x)}</li>`).join("")}</ol><p>L'équipe Talk International</p><p style="font-size:13px;color:#52625f">${esc(fin)}</p></div></div>`;
    try {
      const rep = await fetch("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        headers: { "api-key": BREVO, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ sender: { name: "Talk International", email: MAIL_FROM }, to: [{ email: c.email }], subject: "Votre accès à l'administration de Talk International", htmlContent: html, textContent: texte }),
      });
      if (!rep.ok) throw new Error("Brevo " + rep.status);
      envoyes++;
    } catch (e) {
      erreurs++;
      console.error("Invitation équipe", (e as Error).message);
      await db.from("collaborateurs").update({ mail_le: null }).eq("email", c.email);
    }
  }
  return json({ envoyes, erreurs });
});
