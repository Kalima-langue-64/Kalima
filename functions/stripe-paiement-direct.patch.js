// appliqué au texte de la fonction « stripe » : accès collaborateur, paiement direct au prof, factures automatiques
(v)=>{const r=(a,b,k=1)=>{const n=v.split(a).length-1;if(n!==k)throw new Error(n+' x '+a.slice(0,60));v=v.split(a).join(b)};
r(`// L'élève paie Talk International. La part du prof lui est versée DELAI_JOURS jours après le cours, sauf litige ouvert.`,`// Cours seul : la part du prof va sur son compte Stripe dès le paiement de l'élève, et la commission reste sur le compte de Talk International.
// Forfait, ou prof payé par Payoneer : la part est versée DELAI_JOURS jours après chaque cours, sauf litige ouvert.`);
// --- paiement direct
r(`  ok(await db.from("lessons").update({ paye: true, stripe_payment_intent: sess.payment_intent }).eq("id", l.id));
  return true;
}`,`  // si le versement n'est pas encore visible, il est noté plus tard par partProf
  let v = null; try { v = await versementDirect(sess.payment_intent); } catch (e) { console.error("Versement direct, cours", l.id, (e as Error).message); }
  ok(await db.from("lessons").update({ paye: true, stripe_payment_intent: sess.payment_intent, ...(v ?? {}) }).eq("id", l.id));
  return true;
}
// Paiement direct : la part du prof est déjà partie avec le paiement. null = ancien fonctionnement, versement après le cours
const estDirect = async (pi: string) => !!(await stripe("payment_intents/" + pi, {}, "GET")).transfer_data?.destination;
async function versementDirect(pi: string): Promise<{ stripe_transfer_id: string; verse_montant: number; verse_le: string } | null> {
  const x = await stripe("payment_intents/" + pi, { expand: ["latest_charge.transfer"] }, "GET");
  const tr = x.latest_charge?.transfer;
  if (!x.transfer_data?.destination) return null;
  if (!tr?.id) throw new Error("Versement direct pas encore visible chez Stripe.");
  return { stripe_transfer_id: tr.id, verse_montant: tr.amount / 100, verse_le: new Date(tr.created * 1000).toISOString() };
}
// Rembourse un cours seul. Paiement direct : la part du prof est reprise en même temps. Renvoie la part que Stripe n'a pas pu reprendre, en centimes
async function rembourserCours(l: Any, cle: string, cents?: number): Promise<number> {
  const base = { payment_intent: l.stripe_payment_intent, ...(cents ? { amount: cents } : {}) };
  if (!await estDirect(l.stripe_payment_intent)) { await stripe("refunds", base, "POST", cle); return 0; }
  try { await stripe("refunds", { ...base, reverse_transfer: true }, "POST", cle + "-direct"); return 0; }
  catch (e) {
    // solde du prof trop bas : l'élève est remboursé quand même, Talk International avance la somme
    if (!/insufficient|balance/i.test((e as Error).message)) throw e;
    await stripe("refunds", base, "POST", cle);
    const c = cents ?? Math.round(Number(l.prix) * 100), part = c - Math.round(c * Number(l.commission_pct ?? 15) / 100);
    console.error("Part à récupérer auprès du prof, cours", l.id, part / 100);
    return part;
  }
}`);
r(`async function partProf(l: Any): Promise<{ part: number; charge: string } | null> {
  if (`,`async function partProf(l: Any): Promise<{ part: number; charge: string } | null> {
  const direct = l.forfait_id ? null : await versementDirect(l.stripe_payment_intent);
  // déjà payé en direct : on le note seulement, pour ne jamais verser deux fois
  if (direct) { ok(await db.from("lessons").update(direct).eq("id", l.id)); return null; }
  if (`);
r(`await stripe("refunds", { payment_intent: l.stripe_payment_intent }, "POST", "annulation-cours-" + l.id)`,`await rembourserCours(l, "annulation-cours-" + l.id)`,3);
r(`      const sess = await stripe("checkout/sessions", {
        mode: "payment",
        customer_email: user.email,`,`      // la commission du jour est figée pour ce cours (l'offre de lancement est appliquée par la base)
      const fige = ok(await db.from("lessons").update({ commission_pct: Number(l.ecole_id ? s?.commission_ecole_pct ?? 10 : s?.commission_pct ?? 15) }).eq("id", l.id).select("commission_pct").single());
      const cents = Math.round(Number(l.prix) * 100), dest = aPayer(l), part = cents - Math.round(cents * Number(fige.commission_pct) / 100);
      const direct = dest.mode_versement !== "payoneer" && dest.stripe_account_id && part > 0 ? { transfer_data: { destination: dest.stripe_account_id, amount: part } } : {};
      const creer = (extra: Any) => stripe("checkout/sessions", {
        mode: "payment",
        customer_email: user.email,`);
r(`        payment_intent_data: { metadata: { lesson_id: String(l.id) } },`,`        payment_intent_data: { metadata: { lesson_id: String(l.id) }, ...extra },`);
r(`        cancel_url: origin + "#espace-eleve",
      });
      // la commission du jour est figée pour ce cours
      ok(await db.from("lessons").update({ stripe_session_id: sess.id, commission_pct: Number(l.ecole_id ? s?.commission_ecole_pct ?? 10 : s?.commission_pct ?? 15) }).eq("id", l.id));`,`        cancel_url: origin + "#espace-eleve",
      });
      let sess: Any;
      try { sess = await creer(direct); }
      catch (e) {
        // compte du prof refusé pour le paiement direct : l'élève paie quand même, la part est versée après le cours
        if (!("transfer_data" in direct)) throw e;
        console.error("Paiement direct refusé, cours", l.id, (e as Error).message);
        sess = await creer({});
      }
      ok(await db.from("lessons").update({ stripe_session_id: sess.id }).eq("id", l.id));`);
r("`Votre part, ${euros(part)}, vous sera versée ${DELAI_JOURS} jours après le cours, sauf si un problème est signalé.`","l.verse_le ? `Votre part, ${euros(Number(l.verse_montant))}, est déjà sur votre compte Stripe, qui la vire sur votre banque.` : `Votre part, ${euros(part)}, vous sera versée ${DELAI_JOURS} jours après le cours, sauf si un problème est signalé.`");
r(`paye, commission_pct, created_at, teacher_id, ecole_id, student_id, forfait_id, annule_par, teachers(prenom_affiche)`,`paye, commission_pct, created_at, teacher_id, ecole_id, student_id, forfait_id, annule_par, verse_le, verse_montant, teachers(prenom_affiche)`);
// litige : en paiement direct, la part du prof est reprise avec le remboursement
r(`        await stripe("refunds", { payment_intent: l.stripe_payment_intent, amount: cents }, "POST", "remboursement-litige-" + d.id);`,`        const direct = !l.forfait_id && await estDirect(l.stripe_payment_intent);
        if (direct) aRecuperer = await rembourserCours(l, "remboursement-litige-" + d.id, cents) / 100;
        else await stripe("refunds", { payment_intent: l.stripe_payment_intent, amount: cents }, "POST", "remboursement-litige-" + d.id);`);
r(`        if (l.stripe_transfer_id) {
          const part`,`        if (direct) { /* part déjà reprise ci-dessus */ }
        else if (l.stripe_transfer_id) {
          const part`);
r(`lessons(id, prix, paye, statut, starts_at, teacher_id, commission_pct,`,`lessons(id, forfait_id, prix, paye, statut, starts_at, teacher_id, commission_pct,`);
// --- collaborateur : tout sauf Payoneer, toujours avec le code à 6 chiffres
r(`    const compte = me?.role === "ecole"`,`    const equipe = me?.role === "admin" || (me?.role === "collaborateur" && niveau === "aal2");
    const compte = me?.role === "ecole"`);
r(`    if (p.action === "suspendre" || p.action === "exclure") {
      if (me?.role !== "admin")`,`    if (p.action === "suspendre" || p.action === "exclure") {
      if (!equipe)`);
r(`    if (p.action === "refund") {
      if (me?.role !== "admin")`,`    if (p.action === "refund") {
      if (!equipe)`);
r(`if (a?.role === "admin") await`,`if (a?.role === "admin" || a?.role === "collaborateur") await`);
// --- factures : créées par la base, envoyées une seule fois
r(`// Tâche automatique : envoie chaque e-mail dû`,`// Facture complète dans l'e-mail ; la même est dans l'espace de la personne, à imprimer ou garder en PDF
function mailFacture(f: Any) {
  const e = f.emetteur, c = f.client, com = f.type === "commission", avoir = Number(f.total) < 0, titre = (avoir ? "Avoir" : "Facture") + " " + f.numero, jour = (d: string) => new Date(d).toLocaleDateString("fr-FR", { timeZone: "Europe/Paris" });
  const total = Number(f.total), ht = total / (1 + Number(f.tva_taux) / 100);
  const tva = e.tva === "franchise" ? "TVA non applicable, article 293 B du CGI" : e.tva === "exonere" ? "Exonération de TVA, article 261, 4-4° du CGI" : e.tva === "tva20" ? "N° TVA : " + e.tva_texte : e.tva_texte;
  const bloc = (t: string, x: Any) => \`<td style="vertical-align:top;padding:0 12px 14px 0;width:50%"><b>\${t}</b><br>\${esc(x.nom)}<br>\${esc(x.adresse ?? "").replace(/\\n/g, "<br>")}\${x.numero ? "<br>N° d'entreprise : " + esc(x.numero) : ""}</td>\`;
  const lignes: [string, string][] = Number(f.tva_taux) > 0 ? [["Total HT", euros(ht)], ["TVA 20 %", euros(total - ht)], ["Total TTC", euros(total)]] : [["Total", euros(total)]];
  const intro = com ? "Voici la facture de la commission Talk International. Elle a déjà été retenue sur vos ventes : vous n'avez rien à payer." : avoir ? "Voici votre avoir. Le remboursement est fait sur la carte utilisée pour payer." : "Voici votre facture. Elle est déjà payée.";
  const note = com ? "Commission retenue sur les ventes." : (avoir ? "Remboursé par carte. " : "Payée par carte. ") + "Facture établie par Talk International au nom et pour le compte de " + e.nom + ".";
  const lien = SITE + (com ? "#tableau-prof" : "#espace-eleve");
  const html = \`<div style="background:#f3f5f4;padding:24px;font-family:Arial,sans-serif;color:#10211f"><div style="max-width:560px;margin:auto;background:#fff;border-radius:16px;overflow:hidden"><div style="background:#1f3d3f;color:#fff;padding:18px 24px;font-size:20px;font-weight:bold">Talk International</div><div style="padding:24px;font-size:15px;line-height:1.5"><p style="margin-top:0">Bonjour,</p><p>\${intro}</p><h2 style="font-size:19px;margin:20px 0 4px">\${esc(titre)}</h2><p style="margin:0 0 14px">Date : \${jour(f.created_at)}</p><table style="width:100%;font-size:14px"><tr>\${bloc(com ? "Talk International" : "Vendeur", e)}\${bloc("Client", c)}</tr></table><table style="width:100%;border-collapse:collapse;font-size:14px"><tr><td style="border-top:1px solid #d5dedb;padding:10px 0">\${esc(f.designation)}</td><td style="border-top:1px solid #d5dedb;padding:10px 0;text-align:right;white-space:nowrap">\${euros(Number(f.tva_taux) > 0 ? ht : total)}</td></tr>\${lignes.map(([a, b]) => \`<tr><td style="border-top:1px solid #d5dedb;padding:8px 0;text-align:right"><b>\${a}</b></td><td style="border-top:1px solid #d5dedb;padding:8px 0;text-align:right;white-space:nowrap"><b>\${b}</b></td></tr>\`).join("")}</table><p style="font-size:13px;color:#4a5a57">\${esc(tva ?? "")}<br>\${esc(note)}</p><p><a href="\${esc(lien)}" style="display:inline-block;background:#f8d45c;color:#10211f;padding:12px 20px;border-radius:24px;text-decoration:none;font-weight:bold">Ouvrir mes factures</a></p></div></div></div>\`;
  const texte = \`Bonjour,\\n\\n\${intro}\\n\\n\${titre} du \${jour(f.created_at)}\\n\${e.nom}, \${e.adresse}\${e.numero ? ", n° " + e.numero : ""}\\nClient : \${c.nom}\\n\\n\${f.designation}\\n\${lignes.map(([a, b]) => a + " : " + b).join("\\n")}\\n\${tva ?? ""}\\n\${note}\\n\\n\${lien}\`;
  return { sujet: titre + (com ? " : commission Talk International" : " de " + e.nom), texte, html };
}
async function envoyerFactures() {
  const cree = await db.rpc("generer_factures");
  if (cree.error) throw new Error(cree.error.message);
  const ls = (ok(await db.from("factures").select("*").eq("mail", false).lt("essais", 5).order("id").limit(20)) ?? []) as Any[];
  for (const f of ls) {
    const pris = ok(await db.from("factures").update({ mail: true, essais: f.essais + 1 }).eq("id", f.id).eq("mail", false).select("id"));
    if (!pris?.length || !f.client_id) continue;
    try { await envoyer(f.client_id, mailFacture(f)); }
    catch (e) { console.error("E-mail facture", f.numero, (e as Error).message); await db.from("factures").update({ mail: false }).eq("id", f.id); }
  }
}

// Tâche automatique : envoie chaque e-mail dû`);
r(`  const now = Date.now(), isoT = (t: number) => new Date(t).toISOString();
`,`  const now = Date.now(), isoT = (t: number) => new Date(t).toISOString();
  try { await envoyerFactures(); } catch (e) { console.error("Factures", (e as Error).message); }
`);
return v}
