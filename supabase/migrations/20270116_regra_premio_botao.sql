-- Premiação: a regra ganha botão próprio (Editar regra), separado de quem só apura o prêmio.
-- Botão nasce oculto; o admin libera por pessoa.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo)
values ('governanca-kpis-rh-folha::editar-regra-premio', 'governanca-kpis-rh-folha', 'Editar regra do prêmio', 'botao', 18, true)
on conflict (aba_id) do nothing;
update tata_plus.governanca_abas set label = 'Apurar prêmio' where aba_id = 'governanca-kpis-rh-folha::editar-premio';
