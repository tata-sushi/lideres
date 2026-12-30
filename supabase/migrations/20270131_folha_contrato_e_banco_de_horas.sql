-- Folha de Pagamento › horas do contrato, salário de cada pessoa e a janela do banco de horas. Roteiro: git-claude/folha-base-de-dados.md (Etapa 5).
-- Regras do usuário (30/12/2026):
-- 1) As horas mensais do contrato vêm da aba Direitos do Headcount (dp_rh.colaborador_direitos), e não mais da jornada no RHID. PJ não tem horas.
--    Quem não está nesse cadastro (saiu antes de ele existir ou acabou de entrar): 210; estagiário e aprendiz, 150.
-- 2) O salário de Cargos e Salários é o de 210 horas. Com contrato de 150, a pessoa recebe salário × 150 ÷ 210, no fixo e na hora do banco de horas.
--    Estagiário e aprendiz ficam como estão: o salário do cargo já é o deles.
-- 3) A janela do banco de horas, na coluna BCH de Prêmio + Gorjeta, abre para todos do mês, e não só para quem tem horas a pagar. Mostra também o saldo negativo.
-- Nenhum dado de pessoa neste arquivo.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que as abas leem hoje.
do $$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.equipe_mes(text)', '225699bbdcebfac2644a7e6744e0e756'), ('fechamento_folha.horas_contrato(text,date)', '432ae567f2eef4d7162d7e400ea6fe4b'),
                 ('fechamento_folha.banco_horas_mes(text,text)', '97a7adc323d1d77df73807cd2e17c5a0'), ('fechamento_folha.lancamentos_mes(text)', 'd3b6b54c079a1f95dad92079c707d5a0'),
                 ('fechamento_folha.lancar_horas(text,text,text,integer,text)', '5390a5fa2f51a7a038a6b6dd36f3510c'), ('tata_plus.folha_premio_gorjeta(text,integer)', 'b240acdb449909bc4e7dbdecdfac8d61')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select tata_plus.folha_premiacao('2027-01') as premiacao, tata_plus.folha_gorjeta('2027-01') as gorjeta, tata_plus.folha_premio_gorjeta('2027-01', 1) as variavel, tata_plus.folha_fechamento('2027-01') as fechamento;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- A de antes, com as horas do contrato e o salário da pessoa, e não o do cargo.
-- Contrato: o que vale no último dia da pessoa naquela unidade no mês; se ele ainda não tinha começado, o primeiro que começa depois.
drop function fechamento_folha.equipe_mes(text);
create function fechamento_folha.equipe_mes(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, ponto_gorjeta numeric, ponto_premio numeric,
               inicio date, fim date, admissao date, demissao date, salario numeric, horas_mes integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo, coalesce(b.cargo_id, k.cargo_id) is not null,
         coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0), coalesce(b.ponto_premio, k.ponto_premio, 0),
         b.inicio, b.fim, p.data_admissao, case when p.status = 'Inativo' then p.data_demissao end,
         case when h.horas < 210 and not s.aprende then round(s.salario * h.horas / 210, 2) else s.salario end, h.horas
    from fechamento_folha.pessoa_mes b
    join tata_plus.profiles p on p.matricula = b.matricula
    left join lateral (select c.cargo_id, c.ponto_gorjeta, c.ponto_premio, c.salario_fixo from dp_rh.cargos c
                        where b.cargo_id is null
                          and fechamento_folha.chave_cargo(c.cargo_id) = fechamento_folha.chave_cargo(b.cargo || '-' || b.departamento || '-' || b.unidade)
                        order by c.cargo_id limit 1) k on true
    left join lateral (select d.matricula, (d.detalhes ->> 'horas')::integer as horas from dp_rh.colaborador_direitos d
                        where d.matricula = b.matricula and d.direito = 'contrato' and (d.fim is null or d.fim >= b.fim)
                        order by d.inicio limit 1) c on true
    cross join lateral (select coalesce(b.salario_fixo, k.salario_fixo) as salario, coalesce(b.cargo ~* '(estagi|aprendiz)', false) as aprende) s
    cross join lateral (select case when c.matricula is not null then c.horas when s.aprende then 150 else 210 end as horas) h
   where b.competencia = p_competencia;
$$;

-- Banco de horas de cada pessoa no mês, em minutos.
-- saldo_real: o do RHID no dia do saldo, menos o que já foi enviado neste mês e o que a página pagou antes e ainda não teve baixa. Pode ser negativo;
--   nulo quando o RHID não tem banco de horas da pessoa. saldo: o que dá para pagar; nunca negativo, e zero para quem saiu até o fim do período (sai na rescisão).
-- pagar: escolhido e ainda não enviado; não sai do saldo. demissao: só de quem saiu até o fim do período.
-- valor_hora: com os 50%, sem arredondar; nulo para PJ e quando falta o salário do cargo.
drop function fechamento_folha.banco_horas_mes(text, text);
create function fechamento_folha.banco_horas_mes(p_competencia text, p_matricula text default null)
returns table (matricula text, nome text, saldo integer, saldo_real integer, pagar integer, enviado integer, salario numeric, horas_mes integer, valor_hora numeric, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.fim, fechamento_folha.dia_do_saldo(c.competencia) as dia from fechamento_folha.competencias c where c.competencia = p_competencia),
  pessoa as (
    select distinct on (e.matricula) e.matricula, e.nome, e.salario, e.horas_mes, case when e.demissao <= mes.fim then e.demissao end as demissao
      from mes cross join fechamento_folha.equipe_mes(p_competencia) e where p_matricula is null or e.matricula = p_matricula order by e.matricula, e.inicio desc
  ),
  lancado as (
    select l.matricula, sum(l.minutos) filter (where l.envio is null) as pagar, sum(l.minutos) filter (where l.envio is not null) as enviado
      from fechamento_folha.lancamentos l where l.competencia = p_competencia and l.minutos > 0 group by l.matricula
  )
  select p.matricula, p.nome, case when p.demissao is null then greatest(0, s.saldo_real) else 0 end, s.saldo_real, coalesce(l.pagar, 0)::integer, coalesce(l.enviado, 0)::integer,
         p.salario, p.horas_mes, case when p.salario > 0 then p.salario * 1.5 / p.horas_mes end, p.demissao
    from pessoa p
    cross join mes
    left join lateral (select d.bh_final_min from dp_rh.ponto_dia d where d.matricula = p.matricula and d.data <= mes.dia order by d.data desc limit 1) r on true
    left join lancado l on l.matricula = p.matricula
    left join fechamento_folha.horas_sem_baixa(p_competencia, p_matricula) a on a.matricula = p.matricula
    cross join lateral (select (r.bh_final_min - coalesce(l.enviado, 0) - coalesce(a.minutos, 0))::integer as saldo_real) s;
$$;

-- Os lançamentos do mês, com o tipo. O valor das horas ainda não enviadas segue o salário e o contrato de hoje; no envio, fica gravado.
create or replace function fechamento_folha.lancamentos_mes(p_competencia text)
returns table (id bigint, matricula text, tipo_id text, nome text, grupo text, sentido integer, em_horas boolean, entra_bch boolean, tem_encargo boolean,
               minutos integer, horas_mes integer, valor numeric, obs text, envio integer, texto text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with pessoa as (select distinct on (e.matricula) e.matricula, e.salario, e.horas_mes from fechamento_folha.equipe_mes(p_competencia) e order by e.matricula, e.inicio desc)
  select l.id, l.matricula, l.tipo_id, t.nome, t.grupo, t.sentido, t.em_horas, t.entra_bch, t.tem_encargo, l.minutos, coalesce(p.horas_mes, l.horas_mes),
         coalesce(nullif(fechamento_folha.valor_horas(p.salario, p.horas_mes, l.minutos), 0), l.valor), l.obs, l.envio, l.texto
    from fechamento_folha.lancamentos l
    join fechamento_folha.lancamento_tipos t on t.id = l.tipo_id
    left join pessoa p on p.matricula = l.matricula and l.minutos > 0 and l.envio is null
   where l.competencia = p_competencia;
$$;

-- Um lançamento em horas. O limite é o saldo sem o que já está escolhido; para a contabilidade vão só as horas.
create or replace function fechamento_folha.lancar_horas(p_competencia text, p_matricula text, p_tipo text, p_minutos integer, p_obs text)
returns void
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare b record; v_valor numeric;
begin
  if (p_minutos > 0) is not true then raise exception 'Informe as horas (00:00).'; end if;
  select x.nome, x.salario, x.horas_mes, x.demissao, greatest(0, x.saldo - x.pagar) as livre into b from fechamento_folha.banco_horas_mes(p_competencia, p_matricula) x;
  if b.demissao is not null then raise exception '% saiu no período: o banco de horas é pago na rescisão.', b.nome; end if;
  if p_minutos > b.livre then raise exception 'Maior que o saldo de %, que é de %.', b.nome, fechamento_folha.horas(b.livre); end if;
  if b.horas_mes is null then raise exception '% é PJ na aba Direitos: sem horas de contrato, não dá para calcular o valor.', b.nome; end if;
  v_valor := fechamento_folha.valor_horas(b.salario, b.horas_mes, p_minutos);
  if (v_valor > 0) is not true then raise exception 'O cargo de % está sem salário em Cargos e Salários.', b.nome; end if;
  insert into fechamento_folha.lancamentos (competencia, matricula, tipo_id, minutos, horas_mes, valor, obs) values (p_competencia, p_matricula, p_tipo, p_minutos, b.horas_mes, v_valor, p_obs);
end $$;

-- A leitura da aba Prêmio + Gorjeta: a de antes, com todos os do mês no banco de horas.
create or replace function tata_plus.folha_premio_gorjeta(p_competencia text default null, p_meses integer default 13)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub   text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', (select count(*) from fechamento_folha.competencias k where k.competencia <= c.competencia),
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null)) order by k.competencia)
                from fechamento_folha.competencias k
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true),
    'linhas', (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', v.demissao, 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia <= c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral fechamento_folha.variavel_pessoa(m.competencia) v
                where v_todas or v.matricula = any(v_sub)),
    'transferencias', (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))),
    -- só no mês aberto, de janeiro/2027 em diante: todos do mês, mesmo sem horas a pagar. saldo_real é o que se mostra; saldo, o limite
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'saldo_real', b.saldo_real, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes, 'demissao', b.demissao,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where v_todas or b.matricula = any(v_sub))) end);
end $$;

drop function fechamento_folha.horas_contrato(text, date);
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;

-- Se algo não bater, nada desta migration fica: o contrato é o da aba Direitos, só muda o salário de quem tem menos de 210 horas e não é estagiário nem aprendiz,
-- e nada muda para quem continua com o mesmo contrato e o mesmo salário.
do $$
declare v_n integer; v_nova jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if exists (select 1 from folha_antes a where a.premiacao <> tata_plus.folha_premiacao('2027-01') or a.gorjeta <> tata_plus.folha_gorjeta('2027-01')) then raise exception 'As abas Gorjeta ou Premiação mudaram.'; end if;

  create temp table folha_pessoas as
    select x.*, (x.horas < 210 and x.cargo !~* '(estagi|aprendiz)') is true as proporcional
      from (select j.matricula, j.cargo, j.antes, j.depois, case when c.matricula is not null then c.horas when j.cargo ~* '(estagi|aprendiz)' then 150 else 210 end as horas
              from (select coalesce(a.p, d.p) ->> 'matricula' as matricula, coalesce(a.p, d.p) ->> 'cargo' as cargo, a.p as antes, d.p as depois
                      from (select p from folha_antes f, jsonb_array_elements(f.fechamento -> 'pessoas') p) a
                      full join (select p from jsonb_array_elements(tata_plus.folha_fechamento('2027-01') -> 'pessoas') p) d on d.p ->> 'matricula' = a.p ->> 'matricula') j
              left join dp_rh.contrato_horas_em('2027-01-15') c on c.matricula = j.matricula) x;
  select count(*) into v_n
    from folha_pessoas p
    cross join lateral (select case when p.proporcional then '{horas_mes,valor_hora,salario,fixo,extras,total}'
                                    when p.antes -> 'horas_mes' <> p.depois -> 'horas_mes' then '{horas_mes,valor_hora,extras,total}' else '{}' end::text[] as pode_mudar) q
   where p.antes is null or p.depois is null or (p.depois ->> 'horas_mes')::integer is distinct from p.horas
      or (p.depois ->> 'salario')::numeric is distinct from case when p.proporcional then round((p.antes ->> 'salario')::numeric * p.horas / 210, 2) else (p.antes ->> 'salario')::numeric end
      or p.antes - q.pode_mudar <> p.depois - q.pode_mudar;
  if v_n > 0 then raise exception 'O Fechamento de % pessoa(s) não bate.', v_n; end if;

  v_nova := tata_plus.folha_premio_gorjeta('2027-01', 1);
  select count(*) into v_n
    from (select p from folha_antes f, jsonb_array_elements(f.variavel -> 'linhas') p) a full join (select p from jsonb_array_elements(v_nova -> 'linhas') p) d on d.p = a.p
   where (a.p is null or d.p is null) and coalesce(a.p, d.p) ->> 'matricula' not in (select p.matricula from folha_pessoas p where p.antes <> p.depois);
  if v_n > 0 then raise exception 'Prêmio + Gorjeta mudou para quem não devia.'; end if;

  -- banco de horas: quem já aparecia continua com os mesmos minutos, quem aparece agora não tem o que pagar, e ninguém do mês fica de fora
  select count(*) into v_n
    from folha_pessoas x
    left join (select p from folha_antes f, jsonb_array_elements(f.variavel -> 'banco_horas' -> 'pessoas') p) a on a.p ->> 'matricula' = x.matricula
    left join (select p from jsonb_array_elements(v_nova -> 'banco_horas' -> 'pessoas') p) d on d.p ->> 'matricula' = x.matricula
   where d.p is null
      or (d.p ->> 'saldo')::integer <> case when d.p ->> 'demissao' is null then greatest(0, (d.p ->> 'saldo_real')::integer) else 0 end
      or case when a.p is null then d.p ->> 'demissao' is null and (d.p ->> 'saldo')::integer + (d.p ->> 'pagar')::integer + (d.p ->> 'enviado')::integer > 0
              when x.antes = x.depois then a.p <> d.p - '{saldo_real,demissao}'::text[]
              else a.p - '{horas_mes,salario,valor_hora}'::text[] <> d.p - '{saldo_real,demissao,horas_mes,salario,valor_hora}'::text[] end;
  if v_n > 0 or jsonb_array_length(v_nova -> 'banco_horas' -> 'pessoas') <> (select count(*) from folha_pessoas) then raise exception 'O banco de horas não bate.'; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')))
     or has_function_privilege('anon', 'tata_plus.folha_premio_gorjeta(text,integer)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_premio_gorjeta(text,integer)', 'execute') then raise exception 'Acesso errado nas funções.'; end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes, folha_pessoas;
