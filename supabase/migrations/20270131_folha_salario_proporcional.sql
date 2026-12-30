-- Folha de Pagamento › salário de quem tem contrato menor que 210 horas mensais. Roteiro: git-claude/folha-base-de-dados.md (Etapa 5).
-- Regra do usuário (30/12/2026): o salário de Cargos e Salários é o de 210 horas; quem tem contrato de 150 recebe proporcional: salário × 150 ÷ 210.
-- Estagiário e aprendiz ficam como estão: o salário do cargo já é o deles.
-- Muda o fixo e o valor da hora do banco de horas dessas pessoas. Nenhum dado de pessoa neste arquivo.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que as abas leem hoje.
do $$
begin
  if not exists (select 1 from pg_proc p where p.oid = to_regprocedure('fechamento_folha.equipe_mes(text)') and md5(p.prosrc) = '225699bbdcebfac2644a7e6744e0e756') then
    raise exception 'Mudou no banco: fechamento_folha.equipe_mes. Rever este arquivo antes de aplicar.';
  end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select tata_plus.folha_premiacao('2027-01') as premiacao, tata_plus.folha_gorjeta('2027-01') as gorjeta, tata_plus.folha_premio_gorjeta('2027-01', 1) as variavel, tata_plus.folha_fechamento('2027-01') as fechamento;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- A de antes, com o salário da pessoa, e não o do cargo.
create or replace function fechamento_folha.equipe_mes(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, ponto_gorjeta numeric, ponto_premio numeric,
               inicio date, fim date, admissao date, demissao date, salario numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo, coalesce(b.cargo_id, k.cargo_id) is not null,
         coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0), coalesce(b.ponto_premio, k.ponto_premio, 0),
         b.inicio, b.fim, p.data_admissao, case when p.status = 'Inativo' then p.data_demissao end,
         case when s.horas < 210 and b.cargo !~* '(estagi|aprendiz)' then round(s.salario * s.horas / 210, 2) else s.salario end
    from fechamento_folha.pessoa_mes b
    join tata_plus.profiles p on p.matricula = b.matricula
    left join lateral (select c.cargo_id, c.ponto_gorjeta, c.ponto_premio, c.salario_fixo from dp_rh.cargos c
                        where b.cargo_id is null
                          and fechamento_folha.chave_cargo(c.cargo_id) = fechamento_folha.chave_cargo(b.cargo || '-' || b.departamento || '-' || b.unidade)
                        order by c.cargo_id limit 1) k on true
    cross join lateral (select coalesce(b.salario_fixo, k.salario_fixo) as salario, fechamento_folha.horas_contrato(b.matricula, b.fim) as horas) s
   where b.competencia = p_competencia;
$$;

-- Se algo não bater, nada desta migration fica: só pode mudar quem tem contrato menor que 210 horas e não é estagiário nem aprendiz.
do $$
declare v_n integer;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if exists (select 1 from folha_antes a where a.premiacao <> tata_plus.folha_premiacao('2027-01') or a.gorjeta <> tata_plus.folha_gorjeta('2027-01')) then raise exception 'As abas Gorjeta ou Premiação mudaram.'; end if;

  create temp table folha_pessoas as
    select coalesce(a.x, d.x) ->> 'matricula' as matricula, a.x, d.x as depois, ((a.x ->> 'horas_mes')::integer < 210 and a.x ->> 'cargo' !~* '(estagi|aprendiz)') is true as proporcional
      from (select p as x from folha_antes f, jsonb_array_elements(f.fechamento -> 'pessoas') p) a
      full join (select p as x from jsonb_array_elements(tata_plus.folha_fechamento('2027-01') -> 'pessoas') p) d on d.x ->> 'matricula' = a.x ->> 'matricula';
  select count(*) into v_n from folha_pessoas p
   where p.x is null or p.depois is null
      or case when p.proporcional then (p.depois ->> 'salario')::numeric is distinct from round((p.x ->> 'salario')::numeric * (p.x ->> 'horas_mes')::integer / 210, 2) or p.x - '{salario,valor_hora,fixo,extras,total}'::text[] <> p.depois - '{salario,valor_hora,fixo,extras,total}'::text[]
              else p.x <> p.depois end;
  if v_n > 0 then raise exception 'O Fechamento de % pessoa(s) não bate.', v_n; end if;

  select count(*) into v_n
    from (select p as x from folha_antes f, jsonb_array_elements(f.variavel -> 'linhas') p union all select p from folha_antes f, jsonb_array_elements(f.variavel -> 'banco_horas' -> 'pessoas') p) a
    full join (select p as x from jsonb_array_elements(tata_plus.folha_premio_gorjeta('2027-01', 1) -> 'linhas') p union all select p from jsonb_array_elements(tata_plus.folha_premio_gorjeta('2027-01', 1) -> 'banco_horas' -> 'pessoas') p) d on d.x = a.x
   where (a.x is null or d.x is null) and coalesce(a.x, d.x) ->> 'matricula' not in (select p.matricula from folha_pessoas p where p.proporcional);
  if v_n > 0 then raise exception 'Prêmio + Gorjeta mudou para quem não devia.'; end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes, folha_pessoas;
