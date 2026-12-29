// Talk International : fonction « invitation-eleve » (Supabase Edge Function)
// Envoie à l'élève l'invitation de son prof, avec le lien pour créer son compte. Un seul e-mail par demande, 5 essais au plus.
// Appelée chaque minute par la tâche planifiée « talk-invitations-mail ». Elle ne reçoit et ne renvoie aucune donnée personnelle.
// Utilise les secrets déjà en place : BREVO_API_KEY, MAIL_FROM et SITE_URL (facultatif).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BREVO = Deno.env.get("BREVO_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "";
const SITE = Deno.env.get("SITE_URL") ?? "https://talk-international.com/";
const esc = (x: unknown) => String(x ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
type Ligne = { id: number; email: string; prenom: string; prof_id: string; prof: string; langue: string; essais: number };

Deno.serve(async () => {
  if (!BREVO || !MAIL_FROM) return json({ configure: false });
  const { data, error } = await db.rpc("invitations_a_envoyer");
  if (error) return json({ erreur: "lecture" }, 500);
  let envoyes = 0, erreurs = 0;
  for (const i of (data ?? []) as Ligne[]) {
    // on réserve l'envoi avant d'envoyer, pour ne jamais l'envoyer en double
    const { data: pris } = await db.from("invitations_eleves").update({ mail_le: new Date().toISOString(), essais: i.essais + 1 }).eq("id", i.id).is("mail_le", null).is("retire_le", null).select("id");
    if (!pris?.length) continue;
    const lien = SITE + "?prof=" + encodeURIComponent(i.prof_id);
    const bonjour = `Bonjour ${i.prenom},`;
    const intro = `${i.prof} (${i.langue}) vous invite à suivre vos cours sur Talk International.`;
    const suite = "Créez votre compte gratuit pour réserver vos cours, payer en ligne et retrouver votre prof en visio.";
    const fin = `Vous recevez cet e-mail parce que ${i.prof} a indiqué votre adresse pour vous inviter. Si vous ne connaissez pas ce prof, ne tenez pas compte de ce message : aucun compte n'a été créé.`;
    const texte = `${bonjour}\n\n${intro}\n\n${suite}\n${lien}\n\nL'équipe Talk International\n\n${fin}`;
    const html = `<div style="background:#f3f5f4;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:520px;margin:auto;background:#fff;border-radius:16px;overflow:hidden"><div style="background:#1f3d3f;color:#fff;padding:18px 24px;font-size:20px;font-weight:bold">Talk International</div><div style="padding:24px;font-size:16px;line-height:1.5"><p style="margin-top:0">${esc(bonjour)}</p><p>${esc(intro)}</p><p>${esc(suite)}</p><p><a href="${esc(lien)}" style="display:inline-block;background:#f8d45c;color:#10211f;padding:12px 20px;border-radius:24px;text-decoration:none;font-weight:bold">Créer mon compte</a></p><p>L'équipe Talk International</p><p style="font-size:13px;color:#5b6b69">${esc(fin)}</p></div></div></div>`;
    try {
      const rep = await fetch("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        headers: { "api-key": BREVO, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ sender: { name: "Talk International", email: MAIL_FROM }, to: [{ email: i.email }], subject: `${i.prof} vous invite sur Talk International`, htmlContent: html, textContent: texte }),
      });
      if (!rep.ok) throw new Error("Brevo " + rep.status);
      envoyes++;
    } catch (e) {
      erreurs++;
      console.error("Invitation", i.id, (e as Error).message);
      await db.from("invitations_eleves").update({ mail_le: null }).eq("id", i.id);
    }
  }
  return json({ envoyes, erreurs });
});
