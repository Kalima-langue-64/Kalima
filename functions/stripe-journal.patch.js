// appliqué au texte de la fonction « stripe » : note dans le journal les actions faites par cette fonction (sql/journal.sql)
(v)=>{const r=(a,b)=>{const n=v.split(a).length-1;if(n!==1)throw new Error(n+' x '+a.slice(0,60));v=v.split(a).join(b)};
r(`    const compte = me?.role === "ecole"`,`    // journal de l'administration ; une erreur ici n'empêche jamais l'action
    const noter = async (action: string, cible: string, detail = "") => { try { const x = await db.rpc("noter", { p_qui: user.id, p_action: action, p_cible: cible, p_detail: detail }); if (x.error) throw new Error(x.error.message); } catch (e) { console.error("Journal", (e as Error).message); } };
    const nomDe = async (type: string, id: string) => type === "ecole" ? "École : " + ((await db.from("ecoles").select("nom").eq("id", id).maybeSingle()).data?.nom ?? "") : type === "eleve" ? "Élève : " + ((await db.from("profiles").select("prenom").eq("id", id).maybeSingle()).data?.prenom ?? "") : "Prof : " + ((await db.from("teachers").select("prenom_affiche").eq("id", id).maybeSingle()).data?.prenom_affiche ?? "");
    const compte = me?.role === "ecole"`);
r(`          return json({ ok: true, fin });`,`          await noter("Suspendu", "Élève : " + (el.prenom || ""), duree + motif);
          return json({ ok: true, fin });`);
r(`        return json({ ok: true });
      }
      if (p.type === "eleve") return json(await bannirEleve(String(p.id), motif));
      return json(await exclure(p.type === "ecole", String(p.id), motif));`,`        await noter("Suspendu", ecole ? "École : " + x.nom : "Prof : " + x.prenom_affiche, (ecole ? "" : duree) + motif);
        return json({ ok: true });
      }
      const qui = await nomDe(String(p.type ?? "prof"), String(p.id));
      const res = p.type === "eleve" ? await bannirEleve(String(p.id), motif) : await exclure(p.type === "ecole", String(p.id), motif);
      await noter("Exclu", qui, motif + (res.rembourse ? ". Remboursé aux élèves : " + euros(res.rembourse) : ""));
      return json(res);`);
r(`      return json({ ok: true, refunded: amount, a_recuperer: aRecuperer });`,`      await noter("Litige remboursé", (await nomDe("eleve", d.student_id)) + " et " + (await nomDe("prof", d.teacher_id)).replace("Prof", "prof"), euros(amount) + (d.motif ? ", " + d.motif : ""));
      return json({ ok: true, refunded: amount, a_recuperer: aRecuperer });`);
r(`      return json({ ok: true, total: total / 100, cours: dus.length });`,`      await noter("Versement Payoneer noté", dus.length + " cours", euros(total / 100) + ", référence " + ref);
      return json({ ok: true, total: total / 100, cours: dus.length });`);
return v}
