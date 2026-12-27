// appliqué au texte de la fonction « stripe » : Talk International n'avance jamais d'argent.
// La part du prof attend chez Stripe jusqu'à DELAI_JOURS après le cours ; après un versement, elle est reprise au prof AVANT de rembourser l'élève.
(v)=>{const r=(a,b)=>{const n=v.split(a).length-1;if(n!==1)throw new Error(n+' x '+a.slice(0,60));v=v.split(a).join(b)};
r(`// Cours seul : la part du prof va sur son compte Stripe dès le paiement de l'élève, et la commission reste sur le compte de Talk International.
// Forfait, ou prof payé par Payoneer : la part est versée DELAI_JOURS jours après chaque cours, sauf litige ouvert.`,`// L'argent attend chez Stripe. La part du prof lui est versée DELAI_JOURS jours après chaque cours, sauf litige ouvert ; la commission reste sur le compte de Talk International.`);
r(`      const cents = Math.round(Number(l.prix) * 100), dest = aPayer(l), part = cents - Math.round(cents * Number(fige.commission_pct) / 100);
      const direct = dest.mode_versement !== "payoneer" && dest.stripe_account_id && part > 0 ? { transfer_data: { destination: dest.stripe_account_id, amount: part } } : {};
      const creer = (extra: Any) => stripe("checkout/sessions", {`,`      if (!fige) throw new Error("Cours introuvable.");
      const sess = await stripe("checkout/sessions", {`);
r(`metadata: { lesson_id: String(l.id) }, ...extra },`,`metadata: { lesson_id: String(l.id) } },`);
r(`      let sess: Any;
      try { sess = await creer(direct); }
      catch (e) {
        // compte du prof refusé pour le paiement direct : l'élève paie quand même, la part est versée après le cours
        if (!("transfer_data" in direct)) throw e;
        console.error("Paiement direct refusé, cours", l.id, (e as Error).message);
        sess = await creer({});
      }
`,``);
r(`    // solde du prof trop bas : l'élève est remboursé quand même, Talk International avance la somme
    if (!/insufficient|balance/i.test((e as Error).message)) throw e;
    await stripe("refunds", base, "POST", cle);
    const c = cents ?? Math.round(Number(l.prix) * 100), part = c - Math.round(c * Number(l.commission_pct ?? 15) / 100);
    console.error("Part à récupérer auprès du prof, cours", l.id, part / 100);
    return part;`,`    if (!/insufficient|balance/i.test((e as Error).message)) throw e;
    throw new Error(SANS_AVANCE);`);
r(`async function rembourserCours(`,`const SANS_AVANCE = "Remboursement non fait : la part du prof lui a déjà été versée, et son solde Stripe est trop bas pour la reprendre. Rien n'a été avancé. Réessayez quand il aura de nouveaux paiements, ou voyez avec lui.";
async function rembourserCours(`);
const i=v.indexOf('        const direct = !l.forfait_id && await estDirect('),j=v.indexOf('      ok(await db.from("disputes").update({ statut: "rembourse"');
if(i<0||j<i||j-i>2500)throw new Error('litige');
v=v.slice(0,i)+`        const part = cents - Math.round(cents * Number(l.commission_pct ?? 15) / 100);
        if (!l.forfait_id && await estDirect(l.stripe_payment_intent)) await rembourserCours(l, "remboursement-litige-" + d.id, cents);
        else {
          // part déjà versée au prof : on la reprend d'abord. Si c'est impossible, on ne rembourse pas : Talk International n'avance rien
          if (l.stripe_transfer_id && part > 0) {
            try { await stripe("transfers/" + l.stripe_transfer_id + "/reversals", { amount: part }, "POST", "reprise-avant-litige-" + d.id); }
            catch (e) { console.error("Reprise litige", d.id, (e as Error).message); throw new Error(/insufficient|balance/i.test((e as Error).message) ? SANS_AVANCE : (e as Error).message); }
          } else if (l.verse_le && Number(l.verse_montant) > 0) throw new Error("Remboursement non fait : la part du prof lui a déjà été envoyée par Payoneer et ne peut pas être reprise automatiquement. Voyez avec lui.");
          await stripe("refunds", { payment_intent: l.stripe_payment_intent, amount: cents }, "POST", "remboursement-litige-" + d.id);
        }
      }
`+v.slice(j);
r(`      let aRecuperer = 0;
`,`      const aRecuperer = 0;
`);
return v}
