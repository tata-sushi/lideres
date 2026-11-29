-- Escalas: aba "Elaboração" e botão "elaborar-escala" só para admin (decisão do dono, 29/11/2026).
--
-- Mecanismo da skill, sem mexer no HTML nem nas funções:
--   * Aba é denylist: bloqueia governanca-app-escala::elaboracao para toda pessoa
--     não-admin que abre a página Escalas. Admin nunca entra na lista de bloqueio
--     (gov_minhas_abas_bloqueadas ignora bloqueios de admin).
--   * Botão é allowlist: retira as liberações de governanca-app-escala::elaborar-escala
--     de quem não é admin (cobre Gerar escala, Salvar rascunho, Salvar regra, Nova regra
--     e Criar regra). Admin já passa em pode_botao sem liberação.
-- Pessoa liberada na página Escalas DEPOIS desta data volta a ver a aba (denylist):
-- bloquear de novo no painel do Plus ou rodar esta SQL outra vez (idempotente).

insert into tata_plus.governanca_abas_bloqueios (matricula, aba_id)
select g.matricula, 'governanca-app-escala::elaboracao'
from tata_plus.governanca_acessos_paginas g
join tata_plus.profiles p on p.matricula = g.matricula
where g.pagina_id = 'governanca-app-escala'
  and lower(coalesce(p.perfil, '')) <> 'admin'
  and not exists (select 1 from tata_plus.governanca_abas_bloqueios b
                  where b.matricula = g.matricula and b.aba_id = 'governanca-app-escala::elaboracao');

delete from tata_plus.governanca_abas_liberacoes l
using tata_plus.profiles p
where p.matricula = l.matricula
  and l.aba_id = 'governanca-app-escala::elaborar-escala'
  and lower(coalesce(p.perfil, '')) <> 'admin';
