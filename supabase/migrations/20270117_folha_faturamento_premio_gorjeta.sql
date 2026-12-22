-- Folha de Pagamento: abas Faturamento e Prêmio + Gorjeta; botões Lançar faturamento e Editar presença.
-- Botões nascem ocultos; o admin libera por pessoa.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo) values
  ('governanca-kpis-rh-folha::faturamento', 'governanca-kpis-rh-folha', 'Faturamento', 'aba', 2, true),
  ('governanca-kpis-rh-folha::premio-gorjeta', 'governanca-kpis-rh-folha', 'Prêmio + Gorjeta', 'aba', 5, true),
  ('governanca-kpis-rh-folha::lancar-faturamento', 'governanca-kpis-rh-folha', 'Lançar faturamento', 'botao', 19, true),
  ('governanca-kpis-rh-folha::editar-presenca', 'governanca-kpis-rh-folha', 'Editar presença', 'botao', 20, true)
on conflict (aba_id) do nothing;
update tata_plus.governanca_abas a set ordem = n.ordem
  from (values ('lancamentos', 6), ('fechamento', 7), ('dashboard', 8)) n(slug, ordem)
 where a.aba_id = 'governanca-kpis-rh-folha::' || n.slug;
