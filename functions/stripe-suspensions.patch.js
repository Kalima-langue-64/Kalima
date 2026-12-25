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
r(`  for (const f of forfaits) {
    try {
      const m = await rembourserForfait(f); rembourse += m;`,`  for (const f of forfaits) {
    try {
      if (!ecole) {
        // le prof part : l'élève choisit entre un autre prof et un remboursement. Sans réponse après 30 jours, il est remboursé
        if (f.prof_parti_le) continue;
        ok(await db.from("forfaits").update({ prof_parti_le: new Date().toISOString() }).eq("id", f.id));
        try { if (BREVO && MAIL_FROM) await envoyer(f.student_id, gabarit("Votre forfait : choisissez la suite", f.profiles?.prenom || "", nom + " ne donne plus de cours sur Talk International.", "Il vous reste " + f.restants + " cours, d'une valeur de " + euros(f.restants * Number(f.prix_unitaire)), "Vous pouvez les garder avec un autre prof, ou vous faire rembourser. Choisissez dans « Mes cours ». Sans réponse de votre part dans les 30 jours, nous vous remboursons.", false, "Choisir")); } catch (e) { console.error("E-mail forfait", f.id, (e as Error).message); }
        continue;
      }
      const m = await rembourserForfait(f); rembourse += m;`);
r(`async function versements() {
  let confirmes = 0, verses = 0, erreurs = 0;`,`// Transfert vers un prof moins cher : rend la différence. Peut être relancé sans rembourser deux fois
async function rendreDifference(f: Any) {
  const m = Math.round(Number(f.a_rembourser) * 100);
  if (m > 0) await stripe("refunds", { payment_intent: f.stripe_payment_intent, amount: m }, "POST", "difference-forfait-" + f.id);
  ok(await db.from("forfaits").update({ a_rembourser: 0 }).eq("id", f.id));
}

async function versements() {
  let confirmes = 0, verses = 0, erreurs = 0;
  for (const f of (ok(await db.from("forfaits").select("*").gt("a_rembourser", 0).limit(20)) ?? []) as Any[]) {
    try { await rendreDifference(f); } catch (e) { erreurs++; console.error("Différence forfait", f.id, (e as Error).message); }
  }
  // prof parti et pas de réponse de l'élève après 30 jours, ou forfait bientôt expiré : remboursement
  const jour = 86400000, sans = (ok(await db.from("forfaits").select("*").eq("paye", true).eq("statut", "actif").gt("restants", 0).not("prof_parti_le", "is", null)
    .or("prof_parti_le.lt." + new Date(Date.now() - 30 * jour).toISOString() + ",expire_le.lt." + new Date(Date.now() + jour).toISOString()).limit(20)) ?? []) as Any[];
  for (const f of sans) {
    try {
      const m = await rembourserForfait(f);
      try { if (BREVO && MAIL_FROM) await envoyer(f.student_id, gabarit("Votre forfait est remboursé", "", "Votre prof ne donne plus de cours, et vous n'avez pas choisi d'autre prof.", "Remboursement de vos cours restants : " + euros(m), "L'argent revient sur la carte utilisée pour l'achat, en général sous 5 à 10 jours.", false)); } catch (e) { console.error("E-mail forfait", f.id, (e as Error).message); }
    } catch (e) { erreurs++; console.error("Forfait sans réponse", f.id, (e as Error).message); }
  }`);
r(`    // --- Administrateur : ce qu'il doit envoyer lui-même par Payoneer
`,`    // --- Élève : son prof est parti, garder les cours restants avec un autre prof
    if (p.action === "forfait_transferer") {
      const { data: t } = await db.from("teachers").select("id, prenom_affiche, statut, stripe_ready, stripe_account_id, mode_versement, ecoles(statut, stripe_ready, stripe_account_id, mode_versement)").eq("id", String(p.teacher_id)).single();
      if (!t || t.statut !== "valide") throw new Error("Ce prof n'est pas disponible.");
      if (!payable((t as Any).ecoles?.statut === "valide" ? (t as Any).ecoles : t)) throw new Error("Ce prof n'a pas encore activé ses paiements.");
      const r = ok(await db.rpc("transferer_forfait", { p_id: Number(p.forfait_id), p_eleve: user.id, p_prof: t.id }));
      const { data: f } = await db.from("forfaits").select("*, profiles!forfaits_student_id_fkey(prenom)").eq("id", r.id).single();
      try { await rendreDifference(f); } catch (e) { console.error("Différence forfait", r.id, (e as Error).message); }
      const eleve = f?.profiles?.prenom || "";
      try { if (BREVO && MAIL_FROM) {
        await envoyer(user.id, gabarit("Vos cours sont transférés", eleve, "Vos cours restants sont maintenant avec " + t.prenom_affiche + ".", r.cours + " cours de 50 min à réserver", Number(r.difference) > 0 ? "Ce prof est moins cher : la différence, " + euros(Number(r.difference)) + ", vous est remboursée, en général sous 5 à 10 jours." : "Réservez vos cours quand vous voulez.", false));
        await envoyer(t.id, gabarit("Un élève vous rejoint avec un forfait", t.prenom_affiche, (eleve || "Un élève") + " continue ses cours avec vous.", r.cours + " cours de 50 min déjà payés", f?.ecole_id ? "Votre école reçoit le paiement de ces cours." : "Votre part vous est versée " + DELAI_JOURS + " jours après chaque cours donné.", true));
      } } catch (e) { console.error("E-mail transfert", r.id, (e as Error).message); }
      return json({ ok: true, cours: r.cours, difference: Number(r.difference), prof: t.prenom_affiche });
    }

    // --- Administrateur : ce qu'il doit envoyer lui-même par Payoneer
`);
r(`"Vos cours à venir sont annulés et les élèves remboursés. Les cours déjà donnés`,`"Vos cours à venir sont annulés. Les cours déjà donnés`);
return v}
