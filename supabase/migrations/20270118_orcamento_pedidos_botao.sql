-- Premiação: botão Orçamento de Pedidos no drawer, com permissão própria.
-- Botão nasce oculto; o admin libera por pessoa.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo)
values ('governanca-kpis-rh-folha::orcamento-pedidos', 'governanca-kpis-rh-folha', 'Orçamento de pedidos', 'botao', 21, true)
on conflict (aba_id) do nothing;
