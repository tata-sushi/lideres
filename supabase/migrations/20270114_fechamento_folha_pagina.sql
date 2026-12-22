-- Fechamento da Folha (compliance/kpis/rh/fechamento.html): cadastra página, abas e botões no catálogo.
-- Nasce travada: nenhuma liberação é criada. Só admin abre; o admin libera por pessoa no app.
insert into tata_plus.governanca_paginas (pagina_id, label, url, secao, sub, ordem, ativo)
values ('governanca-kpis-rh-fechamento', 'Fechamento da Folha', '/compliance/kpis/rh/fechamento.html', 'Dashboards', 'RH', 555, true)
on conflict (pagina_id) do nothing;

insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo) values
  ('governanca-kpis-rh-fechamento::sobre', 'governanca-kpis-rh-fechamento', 'Sobre', 'aba', 1, true),
  ('governanca-kpis-rh-fechamento::gorjeta', 'governanca-kpis-rh-fechamento', 'Gorjeta', 'aba', 2, true),
  ('governanca-kpis-rh-fechamento::premiacao', 'governanca-kpis-rh-fechamento', 'Premiação', 'aba', 3, true),
  ('governanca-kpis-rh-fechamento::lancamentos', 'governanca-kpis-rh-fechamento', 'Lançamentos', 'aba', 4, true),
  ('governanca-kpis-rh-fechamento::fechamento', 'governanca-kpis-rh-fechamento', 'Fechamento', 'aba', 5, true),
  ('governanca-kpis-rh-fechamento::dashboard', 'governanca-kpis-rh-fechamento', 'KPIs', 'aba', 6, true),
  ('governanca-kpis-rh-fechamento::nova-gorjeta', 'governanca-kpis-rh-fechamento', 'Lançar gorjeta', 'botao', 7, true),
  ('governanca-kpis-rh-fechamento::excluir-gorjeta', 'governanca-kpis-rh-fechamento', 'Excluir gorjeta', 'botao', 8, true),
  ('governanca-kpis-rh-fechamento::editar-premio', 'governanca-kpis-rh-fechamento', 'Avaliar prêmio', 'botao', 9, true),
  ('governanca-kpis-rh-fechamento::novo-lancamento', 'governanca-kpis-rh-fechamento', 'Novo lançamento', 'botao', 10, true),
  ('governanca-kpis-rh-fechamento::excluir-lancamento', 'governanca-kpis-rh-fechamento', 'Excluir lançamento', 'botao', 11, true),
  ('governanca-kpis-rh-fechamento::conferir-fechamento', 'governanca-kpis-rh-fechamento', 'Conferir colaborador', 'botao', 12, true),
  ('governanca-kpis-rh-fechamento::concluir-etapa', 'governanca-kpis-rh-fechamento', 'Concluir / reabrir etapa', 'botao', 13, true),
  ('governanca-kpis-rh-fechamento::fechar-mes', 'governanca-kpis-rh-fechamento', 'Fechar o mês', 'botao', 14, true),
  ('governanca-kpis-rh-fechamento::exportar-csv', 'governanca-kpis-rh-fechamento', 'Exportar CSV', 'botao', 15, true)
on conflict (aba_id) do nothing;
