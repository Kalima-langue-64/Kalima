// appliqué au texte de la fonction « stripe »
(v)=>{const r=(a,b)=>{const n=v.split(a).length-1;if(n!==1)throw new Error(n+' x '+a.slice(0,60));v=v.replace(a,()=>b)};
r('Deno.serve(async (req) => {',`// Bannissement d'un élève : plus de réservation ni de message, cours à venir annulés et remboursés. Peut être relancé sans rien rembourser deux fois
async function bannirEleve(id: string, motif: string) {
  const { data: x } = await db.from("profiles").select("id, role, prenom").eq("id", id).single();
  if (!x || x.role !== "eleve") throw new Error("Élève introuvable.");
  const { data: avant } = await db.from("eleves_bloques").select("banni").eq("student_id", id).maybeSingle();
  ok(await db.from("eleves_bloques").upsert({ student_id: id, motif, jusqu_au: null, banni: !!avant?.banni }, { onConflict: "student_id" }));
  let annules = 0, rembourse = 0; const erreurs: string[] = [];
  const cours = (ok(await db.from("lessons").select("*").eq("student_id", id).eq("statut", "reserve").gt("starts_at", new Date().toISOString())) ?? []) as Any[];
  for (const l of cours) {
    const pris = ok(await db.from("lessons").update({ statut: "annule", annule_par: "eleve", annule_le: new Date().toISOString() }).eq("id", l.id).eq("statut", "reserve").select("id"));
    if (!pris?.length) continue;
    try {
      if (l.paye && Number(l.prix) > 0) {
        if (l.forfait_id) ok(await db.rpc("rendre_cours_forfait", { p_id: l.forfait_id }));
        else { await stripe("refunds", { payment_intent: l.stripe_payment_intent }, "POST", "annulation-cours-" + l.id); rembourse += Number(l.prix); }
      }
      annules++;
      await db.from("availability").upsert({ teacher_id: l.teacher_id, starts_at: l.starts_at }, { onConflict: "teacher_id,starts_at", ignoreDuplicates: true });
    } catch (e) {
      await db.from("lessons").update({ statut: "reserve", annule_par: null, annule_le: null }).eq("id", l.id);
      erreurs.push("cours " + l.id + " : " + (e as Error).message);
    }
  }
  const forfaits = (ok(await db.from("forfaits").select("*").eq("student_id", id).eq("paye", true).eq("statut", "actif").gt("restants", 0)) ?? []) as Any[];
  for (const f of forfaits) {
    try { rembourse += await rembourserForfait(f); } catch (e) { erreurs.push("forfait " + f.id + " : " + (e as Error).message); }
  }
  if (!erreurs.length) ok(await db.from("eleves_bloques").update({ banni: true }).eq("student_id", id));
  if (!erreurs.length && !avant?.banni) try { if (BREVO && MAIL_FROM) await envoyer(id, gabarit("Votre compte est fermé", x.prenom || "", "Vous ne pouvez plus réserver de cours ni écrire aux profs sur Talk International.", "Motif : " + motif, "Vos cours à venir sont annulés, et ce que vous avez payé pour eux vous est remboursé. Pour contester cette décision, utilisez la page Contact du site : nous vous répondons avec nos raisons.", false, "Contacter l'équipe", "#contact")); } catch (e) { console.error("E-mail bannissement", (e as Error).message); }
  return { ok: !erreurs.length, annules, rembourse: Math.round(rembourse * 100) / 100, erreurs };
}

Deno.serve(async (req) => {`);
r(`      if (p.action === "suspendre") {
        const ecole = p.type === "ecole";`,`      if (p.action === "suspendre") {
        // jours : durée de la suspension ; 0 ou absent = jusqu'à réactivation par l'administrateur
        const jours = Number(p.jours ?? 0);
        if (!Number.isInteger(jours) || jours < 0 || jours > 365) throw new Error("Durée de suspension incorrecte.");
        const fin = jours ? new Date(Date.now() + jours * 86400000).toISOString() : null;
        const duree = fin ? "Suspension jusqu'au " + quand(fin) + ". " : "";
        if (p.type === "eleve") {
          const { data: el } = await db.from("profiles").select("id, role, prenom").eq("id", String(p.id)).single();
          if (!el || el.role !== "eleve") throw new Error("Élève introuvable.");
          ok(await db.from("eleves_bloques").upsert({ student_id: el.id, motif, depuis: new Date().toISOString(), jusqu_au: fin, banni: false }, { onConflict: "student_id" }));
          try { if (BREVO && MAIL_FROM) await envoyer(el.id, gabarit("Votre compte est suspendu", el.prenom || "", "Vous ne pouvez plus réserver de cours ni écrire aux profs pour le moment.", duree + "Motif : " + motif, "Les cours déjà réservés sont maintenus. Pour contester cette décision ou la régler, utilisez la page Contact du site.", false, "Contacter l'équipe", "#contact")); } catch (e) { console.error("E-mail suspension", (e as Error).message); }
          return json({ ok: true, fin });
        }
        const ecole = p.type === "ecole";`);
r(`        if (!x) throw new Error("Ce compte n'est pas en ligne.");`,`        if (!x) throw new Error("Ce compte n'est pas en ligne.");
        if (fin && !ecole) ok(await db.from("suspensions_prof").upsert({ teacher_id: x.id, jusqu_au: fin }, { onConflict: "teacher_id" }));`);
r(`: "Votre profil n'est plus visible par les élèves pour le moment.", "Motif : " + motif,`,`: "Votre profil n'est plus visible par les élèves pour le moment.", (ecole ? "" : duree) + "Motif : " + motif,`);
r(`      return json(await exclure(p.type === "ecole", String(p.id), motif));`,`      if (p.type === "eleve") return json(await bannirEleve(String(p.id), motif));
      return json(await exclure(p.type === "ecole", String(p.id), motif));`);
return v}
