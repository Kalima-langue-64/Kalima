// Talk International : fonction « rappel-dossier » (Supabase Edge Function, option « Verify JWT » désactivée)
// Envoie un seul rappel aux profs et aux écoles dont le dossier est incomplet 3 jours après l'inscription, avec 5 essais au plus.
// Appelée chaque jour par la tâche planifiée « talk-rappel-dossier ». Elle ne reçoit et ne renvoie aucune donnée personnelle.
// Utilise les secrets déjà en place : BREVO_API_KEY, MAIL_FROM et SITE_URL (facultatif).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const BREVO = Deno.env.get("BREVO_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "";
const SITE = Deno.env.get("SITE_URL") ?? "https://talk-international.com/";
const esc = (x: unknown) => String(x ?? "").replace(/[&<>"']/g, (c) => "&#" + c.charCodeAt(0) + ";");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
type Ligne = { user_id: string; email: string; prenom: string | null; role: string; manque: string[] };

Deno.serve(async () => {
  if (!BREVO || !MAIL_FROM) return json({ configure: false });
  const { data, error } = await db.rpc("dossiers_incomplets");
  if (error) return json({ erreur: "lecture" }, 500);
  let envoyes = 0, erreurs = 0;
  for (const p of (data ?? []) as Ligne[]) {
    // on réserve l'envoi avant d'envoyer, pour ne jamais l'envoyer en double
    await db.from("rappels_dossier").upsert({ user_id: p.user_id }, { onConflict: "user_id", ignoreDuplicates: true });
    const { data: r } = await db.from("rappels_dossier").select("essais").eq("user_id", p.user_id).single();
    const { data: pris } = await db.from("rappels_dossier").update({ mail_le: new Date().toISOString(), essais: (r?.essais ?? 0) + 1 }).eq("user_id", p.user_id).is("mail_le", null).select("user_id");
    if (!pris?.length) continue;
    const ecole = p.role === "ecole", lien = SITE + (ecole ? "#espace-ecole" : "#tableau-prof");
    const bonjour = "Bonjour" + (p.prenom ? " " + p.prenom : "") + ",";
    const intro = `Votre inscription sur Talk International est presque terminée. Pour mettre ${ecole ? "votre école" : "votre profil"} en ligne, il nous manque :`;
    const suite = "Ajoutez-les dans votre espace. Nous vérifions ensuite votre dossier. Si vous venez de les envoyer, ne tenez pas compte de ce message.";
    const texte = `${bonjour}\n\n${intro}\n${p.manque.map((m) => "- " + m).join("\n")}\n\n${suite}\n${lien}\n\nL'équipe Talk International`;
    const html = `<div style="background:#f3f5f4;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:520px;margin:auto;background:#fff;border-radius:16px;overflow:hidden"><div style="background:#1f3d3f;color:#fff;padding:18px 24px;font-size:20px;font-weight:bold">Talk International</div><div style="padding:24px;font-size:16px;line-height:1.5"><p style="margin-top:0">${esc(bonjour)}</p><p>${esc(intro)}</p><ul>${p.manque.map((m) => "<li><b>" + esc(m) + "</b></li>").join("")}</ul><p>${esc(suite)}</p><p><a href="${esc(lien)}" style="display:inline-block;background:#f8d45c;color:#10211f;padding:12px 20px;border-radius:24px;text-decoration:none;font-weight:bold">Compléter mon dossier</a></p><p>L'équipe Talk International</p></div></div></div>`;
    try {
      const rep = await fetch("https://api.brevo.com/v3/smtp/email", {
        method: "POST",
        headers: { "api-key": BREVO, "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ sender: { name: "Talk International", email: MAIL_FROM }, to: [{ email: p.email }], subject: "Votre inscription : il manque un élément", htmlContent: html, textContent: texte }),
      });
      if (!rep.ok) throw new Error("Brevo " + rep.status);
      envoyes++;
    } catch (e) {
      erreurs++;
      console.error("Rappel dossier", p.user_id, (e as Error).message);
      await db.from("rappels_dossier").update({ mail_le: null }).eq("user_id", p.user_id);
    }
  }
  return json({ envoyes, erreurs });
});
