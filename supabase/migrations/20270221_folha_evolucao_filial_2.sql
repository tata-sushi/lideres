-- Folha de Pagamento, Evolução: a filial 2 da folha também é o Itaim.
-- Era outro CNPJ no mesmo endereço, e em agosto/2021 todos passaram para a filial 1. Sem isto, a aba mostraria "Filial 2" e uma transferência que não houve.
-- A unidade é uma coluna que o banco calcula pelo número da filial, e é pelo nome dela que folha_evolucao vê uma transferência. As folhas já gravadas não têm filial 2: nenhuma unidade muda.
do $antes$
begin
  if exists (select 1 from fechamento_folha.folha_extrato_pessoas p where p.filial = 2) then raise exception 'Já há folha com a filial 2. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('lock_timeout', '5s', true);
  perform set_config('folha.unidades', (select coalesce(md5(string_agg(p.id || ' ' || p.unidade, '|' order by p.id)), 'nada') from fechamento_folha.folha_extrato_pessoas p), true);
end $antes$;

alter table fechamento_folha.folha_extrato_pessoas alter column unidade set expression as (
  case filial when 1 then 'Itaim' when 2 then 'Itaim' when 3 then 'Administrativo' when 4 then 'Mooca' when 5 then 'Tatá House Itaim' when 6 then 'Lapa' when 7 then 'Pinheiros' when 8 then 'Poke - Pinheiros'
              else 'Filial ' || filial::text end);

-- As unidades gravadas têm de continuar iguais. Depois, um ensaio com uma folha inventada, desfeito no fim.
do $depois$
declare v_2 text; v_9 text;
begin
  if (select coalesce(md5(string_agg(p.id || ' ' || p.unidade, '|' order by p.id)), 'nada') from fechamento_folha.folha_extrato_pessoas p) is distinct from current_setting('folha.unidades') then raise exception 'Alguma unidade mudou. Nada foi aplicado.'; end if;
  begin
    insert into fechamento_folha.folha_extrato_arquivos (competencia, folha, arquivo) values ('1999-01', 'Mensal', 'ENSAIO');
    insert into fechamento_folha.folha_extrato_pessoas (arquivo_id, matricula, filial, nome, proventos, descontos, liquido) select a.id, 'ENSAIO', f, 'ENSAIO', 1, 0, 1 from fechamento_folha.folha_extrato_arquivos a cross join unnest(array[2, 9]) f where a.arquivo = 'ENSAIO';
    select max(p.unidade) filter (where p.filial = 2), max(p.unidade) filter (where p.filial = 9) into v_2, v_9 from fechamento_folha.folha_extrato_pessoas p where p.matricula = 'ENSAIO';
    raise exception using errcode = 'ENSA1', message = 'desfaz';
  exception when sqlstate 'ENSA1' then null;
  end;
  if v_2 is distinct from 'Itaim' or v_9 is distinct from 'Filial 9' then raise exception 'A filial 2 saiu como % e a 9 como %. Nada foi aplicado.', v_2, v_9; end if;
  if exists (select 1 from fechamento_folha.folha_extrato_arquivos a where a.arquivo = 'ENSAIO') then raise exception 'O ensaio não foi desfeito.'; end if;
end $depois$;
