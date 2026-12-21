-- Admissão › ficha: botão "TXT da folha" (arquivo de importação da Cadis / Domínio).
-- Botão nasce oculto (allowlist): o admin libera por pessoa no app.
-- Rodar ANTES de publicar a página: sem o cadastro, o gate não esconde o botão.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo)
values ('governanca-kpis-rh-admissao::gerar-txt-folha', 'governanca-kpis-rh-admissao', 'Gerar TXT da folha (Cadis)', 'botao', 111, true)
on conflict (aba_id) do update
   set pagina_id = excluded.pagina_id, label = excluded.label, tipo = excluded.tipo, ativo = true;
