-- Folha de Pagamento, Gorjeta: lugar para os encargos da gorjeta de abril/2018 a dezembro/2023, como estão nas planilhas da época.
-- É uma foto: nada é calculado, e os campos não precisam fechar entre si. O total da planilha não inclui o INSS e já desconta a contribuição sindical.
-- Nasce vazia. Só aceita linha nova, direto no banco, e nenhuma tela lê ainda.
create table fechamento_folha.gorjeta_encargos_historico (
  competencia           text not null,
  matricula             text not null,
  unidade               text not null,
  decimo_terceiro       numeric(14,2),
  ferias                numeric(14,2),        -- 1/3 de férias
  fgts                  numeric(14,2),
  inss                  numeric(14,2),        -- não existe nas planilhas antes de março/2021
  contribuicao_sindical numeric(14,2),        -- o valor descontado, sem sinal
  total                 numeric(14,2),        -- o da planilha, não a soma
  atualizado_em         timestamptz,
  atualizado_por        text,
  constraint gorjeta_encargos_historico_pkey primary key (competencia, matricula, unidade),
  constraint gorjeta_encargos_historico_pessoa foreign key (competencia, matricula, unidade) references fechamento_folha.resultado_mes (competencia, matricula, unidade),   -- só de quem tem a gorjeta gravada
  constraint gorjeta_encargos_historico_periodo check (competencia < '2024-01'),
  constraint gorjeta_encargos_historico_valores check (coalesce(least(decimo_terceiro, ferias, fgts, inss, contribuicao_sindical, total) >= 0, true))
);
alter table fechamento_folha.gorjeta_encargos_historico enable row level security;
revoke all on fechamento_folha.gorjeta_encargos_historico from public, anon, authenticated, service_role;

-- Depois de gravada, a linha não muda nem sai.
create function fechamento_folha.travar_historico()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  raise exception 'A tabela % guarda uma foto: a linha não muda nem sai.', tg_table_name;
end $$;
revoke all on function fechamento_folha.travar_historico() from public, anon, authenticated, service_role;

create trigger carimbar_atualizacao   before insert or update on fechamento_folha.gorjeta_encargos_historico for each row execute function registro.carimbar_atualizacao();
create trigger registrar_movimentacao after insert or delete or update on fechamento_folha.gorjeta_encargos_historico for each row execute function registro.registrar_movimentacao('competencia', 'matricula', 'unidade');
create trigger registrar_truncate     after truncate on fechamento_folha.gorjeta_encargos_historico for each statement execute function registro.registrar_truncate();
create trigger travar_historico       before update or delete on fechamento_folha.gorjeta_encargos_historico for each row execute function fechamento_folha.travar_historico();
create trigger travar_truncate        before truncate on fechamento_folha.gorjeta_encargos_historico for each statement execute function fechamento_folha.travar_historico();

-- Um ensaio com valores inventados, desfeito no fim: entra, com campo vazio e sem fechar a soma, e depois não muda nem sai.
do $ensaio$
declare v_erro text; v_n integer;
begin
  begin
    insert into fechamento_folha.gorjeta_encargos_historico (competencia, matricula, unidade, decimo_terceiro, ferias, fgts, contribuicao_sindical, total)
    select r.competencia, r.matricula, r.unidade, 10, 3.33, 1, 2, 999 from fechamento_folha.resultado_mes r where r.competencia < '2024-01' order by r.competencia, r.matricula limit 1;
    get diagnostics v_n = row_count;
    if v_n > 0 then
      begin update fechamento_folha.gorjeta_encargos_historico set total = 1; v_erro := 'aceitou alterar'; exception when raise_exception then null; end;
      begin delete from fechamento_folha.gorjeta_encargos_historico; v_erro := 'aceitou apagar'; exception when raise_exception then null; end;
    end if;
    raise exception using errcode = 'ENSA1', message = 'desfaz';
  exception when sqlstate 'ENSA1' then null;
  end;
  if v_erro is not null then raise exception 'O ensaio não saiu como devia: %. Nada foi aplicado.', v_erro; end if;
  if exists (select 1 from fechamento_folha.gorjeta_encargos_historico) then raise exception 'O ensaio não foi desfeito.'; end if;
  if exists (select 1 from unnest(array['anon', 'authenticated']) x(r) where has_table_privilege(x.r, 'fechamento_folha.gorjeta_encargos_historico', 'select') or has_table_privilege(x.r, 'fechamento_folha.gorjeta_encargos_historico', 'insert')
                                                                                 or has_function_privilege(x.r, 'fechamento_folha.travar_historico()', 'execute')) then raise exception 'Acesso errado na tabela. Nada foi aplicado.'; end if;
end $ensaio$;
