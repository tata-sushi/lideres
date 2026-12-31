-- Folha de Pagamento › Premiação: quem recebe prêmio passa a vir da tabela de Direitos (Headcount › aba Direitos). Roteiro: git-claude/folha-base-de-dados.md (Etapa 4).
-- Diretriz do usuário (30/12/2026): Direitos diz quem recebe; o cargo diz quantos pontos. Vale de janeiro/2027 em diante. A tabela de cargos e os meses anteriores não mudam.
-- Este arquivo não traz dado de pessoa: a carga das pessoas roda à parte, direto no banco.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que as telas mostram hoje.
do $$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.equipe_mes(text)', 'fb5d357740a19d3225584670ec737807'), ('fechamento_folha.rotina_diaria(date)', '495e68342ef6d83acea05c98fe546639'),
                 ('public.hc_direitos_listar()', 'e42f98b2d02f9db24f1a8075a4fe896c'), ('public.hc_direitos_historico(text)', '1a978d5809e44b486b5fe5206ae010b2'), ('public.hc_direitos_salvar(jsonb)', '831203e125bac90956bb5b33dd2ac169')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', jsonb_build_object('premiacao', tata_plus.folha_premiacao(), 'variavel', tata_plus.folha_premio_gorjeta(), 'fechamento', tata_plus.folha_fechamento(), 'gorjeta', tata_plus.folha_gorjeta(),
            'direitos', (select jsonb_agg(to_jsonb(h) order by h.matricula) from public.hc_direitos_listar() h))::text, false);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- O direito 'premio' entra ao lado do 'contrato', com as mesmas datas e o mesmo histórico. detalhes = {"recebe": true} ou {"recebe": false}.
alter table dp_rh.colaborador_direitos
  drop constraint colaborador_direitos_direito_check,
  add constraint colaborador_direitos_direito_check check (direito in ('contrato', 'premio')),
  add constraint colaborador_direitos_premio_check check (direito <> 'premio' or jsonb_typeof(detalhes -> 'recebe') is not distinct from 'boolean');

-- A de antes. O ponto de prêmio é o do cargo, menos para quem não recebe em Direitos. Vale o registro do último dia da pessoa naquela unidade no mês, para o mês inteiro.
-- Quem ainda não tem registro nesse dia fica como está no cargo; quem tinha e acabou, não recebe. Mês fechado lê a foto e não muda.
create or replace function fechamento_folha.equipe_mes(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, ponto_gorjeta numeric, ponto_premio numeric,
               inicio date, fim date, admissao date, demissao date, salario numeric, horas_mes integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo, coalesce(b.cargo_id, k.cargo_id) is not null,
         coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0), case when t.recebe is false then 0 else coalesce(b.ponto_premio, k.ponto_premio, 0) end,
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
    left join lateral (select (d.detalhes ->> 'recebe')::boolean and (d.fim is null or d.fim >= b.fim) as recebe from dp_rh.colaborador_direitos d
                        where d.matricula = b.matricula and d.direito = 'premio' and d.inicio <= b.fim
                        order by d.inicio desc limit 1) t on p_competencia >= '2027-01'
    cross join lateral (select coalesce(b.salario_fixo, k.salario_fixo) as salario, coalesce(b.cargo ~* '(estagi|aprendiz)', false) as aprende) s
    cross join lateral (select case when c.matricula is not null then c.horas when s.aprende then 150 else 210 end as horas) h
   where b.competencia = p_competencia;
$$;

-- Quem está no mês em cargo com ponto de prêmio e ainda não tem registro em Direitos entra lá como quem recebe. Quem já tem registro não muda.
create or replace function fechamento_folha.registrar_direito_premio(p_competencia text)
returns integer
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_n integer;
begin
  insert into dp_rh.colaborador_direitos (matricula, direito, inicio, detalhes)
  select e.matricula, 'premio', greatest(date '2027-01-01', min(e.inicio)), '{"recebe": true}'
    from fechamento_folha.equipe_mes(p_competencia) e
    join tata_plus.profiles p on p.matricula = e.matricula and p.status = 'Ativo'
   where e.ponto_premio > 0 and not exists (select 1 from dp_rh.colaborador_direitos d where d.matricula = e.matricula and d.direito = 'premio')
   group by e.matricula
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function fechamento_folha.registrar_direito_premio(text) from public, anon, authenticated;

-- A de antes, registrando em Direitos quem entra em cargo com ponto de prêmio.
create or replace function fechamento_folha.rotina_diaria(p_hoje date default (now() at time zone 'America/Sao_Paulo')::date)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_fim date; v_novo date; v_lotacoes integer; v_base jsonb := '{}'; r record;
begin
  loop                                                -- abre o mês que começou: do dia 16 ao dia 15
    select max(c.fim) into v_fim from fechamento_folha.competencias c;
    exit when v_fim is null or v_fim >= p_hoje;
    v_novo := (v_fim + interval '1 month')::date;
    insert into fechamento_folha.competencias (competencia, inicio, fim)
    values (to_char(v_novo, 'YYYY-MM'), v_fim + 1, v_novo);
    insert into fechamento_folha.etapas (competencia, etapa)
    select to_char(v_novo, 'YYYY-MM'), e from unnest(array['gorjeta', 'premiacao', 'lancamentos']) e;
  end loop;

  v_lotacoes := fechamento_folha.atualizar_lotacoes();

  for r in select c.competencia from fechamento_folha.competencias c
            where c.competencia >= '2026-12'          -- antes disso, a base é a da planilha (resultado_mes)
              and c.inicio <= p_hoje
              and fechamento_folha.competencia_aberta(c.competencia)
            order by c.inicio loop
    v_base := v_base || jsonb_build_object(r.competencia, fechamento_folha.montar_base(r.competencia));
    if r.competencia >= '2027-01' then
      perform fechamento_folha.criar_regra(r.competencia);
      perform fechamento_folha.copiar_retencao(r.competencia);
      perform fechamento_folha.registrar_direito_premio(r.competencia);
    end if;
  end loop;
  return jsonb_build_object('dia', p_hoje, 'lotacoes', v_lotacoes, 'base', v_base);
end $$;

-- ───────────────────────── Headcount › aba Direitos ─────────────────────────
-- A tela de hoje continua igual: só mostra e grava o contrato. O prêmio fica pronto para quando ela mostrar.
-- A de antes, com o prêmio de cada pessoa na última coluna.
drop function public.hc_direitos_listar();
create function public.hc_direitos_listar()
returns table (matricula text, nome text, cargo text, unidade text, departamento text, data_admissao date,
               contrato jsonb, data_minima date, premio jsonb)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt    text    := tata_plus.minha_matricula();
  v_todas boolean := dp_rh.ferias_eh_rh(v_mt);
  v_sub   text[]  := tata_plus.minha_subarvore();
  v_hoje  date    := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-hc') then
    raise exception 'sem acesso a esta página';
  end if;
  return query
  select p.matricula::text, p.nome::text, p.cargo::text, p.unidade::text, p.departamento::text, p.data_admissao,
         (select jsonb_build_object('id', d.id, 'inicio', d.inicio, 'fim', d.fim,
                                    'vinculo', d.detalhes->>'vinculo',
                                    'horas', (d.detalhes->>'horas')::int)
            from dp_rh.colaborador_direitos d
           where d.matricula = p.matricula::text and d.direito = 'contrato'
             and (d.fim is null or d.fim >= v_hoje)
           order by (d.inicio <= v_hoje) desc, d.inicio
           limit 1),
         dp_rh.direitos_data_minima(),
         (select jsonb_build_object('id', d.id, 'inicio', d.inicio, 'fim', d.fim, 'recebe', d.detalhes->'recebe')
            from dp_rh.colaborador_direitos d
           where d.matricula = p.matricula::text and d.direito = 'premio'
             and (d.fim is null or d.fim >= v_hoje)
           order by (d.inicio <= v_hoje) desc, d.inicio
           limit 1)
    from tata_plus.profiles p
   where p.status = 'Ativo'
     and (v_todas or p.matricula::text = any(v_sub))
   order by p.nome;
end $$;
revoke all on function public.hc_direitos_listar() from public, anon;
grant execute on function public.hc_direitos_listar() to authenticated;

-- A de antes, só com o contrato: a tela escreve "Contrato" em todas as linhas.
create or replace function public.hc_direitos_historico(p_matricula text)
returns table (id uuid, direito text, inicio date, fim date, detalhes jsonb, atualizado_em timestamptz, atualizado_por text)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt text := tata_plus.minha_matricula();
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-hc') then
    raise exception 'sem acesso a esta página';
  end if;
  if not dp_rh.ferias_eh_rh(v_mt) and not (p_matricula = any(tata_plus.minha_subarvore())) then
    raise exception 'colaborador fora da sua equipe';
  end if;
  return query
  select d.id, d.direito, d.inicio, d.fim, d.detalhes, d.atualizado_em, d.atualizado_por
    from dp_rh.colaborador_direitos d
   where d.matricula = p_matricula and d.direito = 'contrato'
   order by d.direito, d.inicio desc;
end $$;
-- O histórico de um direito só ('contrato' ou 'premio').
create or replace function public.hc_direitos_historico(p_matricula text, p_direito text)
returns table (id uuid, direito text, inicio date, fim date, detalhes jsonb, atualizado_em timestamptz, atualizado_por text)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt text := tata_plus.minha_matricula();
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-hc') then
    raise exception 'sem acesso a esta página';
  end if;
  if not dp_rh.ferias_eh_rh(v_mt) and not (p_matricula = any(tata_plus.minha_subarvore())) then
    raise exception 'colaborador fora da sua equipe';
  end if;
  return query
  select d.id, d.direito, d.inicio, d.fim, d.detalhes, d.atualizado_em, d.atualizado_por
    from dp_rh.colaborador_direitos d
   where d.matricula = p_matricula and d.direito = p_direito
   order by d.inicio desc;
end $$;
revoke all on function public.hc_direitos_historico(text, text) from public, anon;
grant execute on function public.hc_direitos_historico(text, text) to authenticated;

-- A de antes, aceitando também o prêmio: {matricula, direito: 'premio', inicio, detalhes: {recebe: true ou false}}.
create or replace function public.hc_direitos_salvar(p_mudancas jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt    text    := tata_plus.minha_matricula();
  v_todas boolean;
  v_sub   text[];
  v_min   date    := dp_rh.direitos_data_minima();
  v_hoje  date    := (now() at time zone 'America/Sao_Paulo')::date;
  m       jsonb;
  v_mat   text;
  v_dir   text;
  v_ini   date;
  v_vinc  text;
  v_horas int;
  v_det   jsonb;
  v_ab    dp_rh.colaborador_direitos%rowtype;
  v_n     int := 0;
begin
  if v_mt is null then
    return jsonb_build_object('ok', false, 'erro', 'sem login');
  end if;
  if not tata_plus.pode_botao('governanca-kpis-rh-hc::editar-direitos') then
    return jsonb_build_object('ok', false, 'erro', 'sem permissão para editar direitos');
  end if;
  if jsonb_typeof(p_mudancas) is distinct from 'array' then
    return jsonb_build_object('ok', false, 'erro', 'lista de mudanças inválida');
  end if;
  v_todas := dp_rh.ferias_eh_rh(v_mt);
  v_sub   := tata_plus.minha_subarvore();

  for m in select * from jsonb_array_elements(p_mudancas) loop
    v_mat := nullif(btrim(m->>'matricula'), '');
    v_dir := coalesce(m->>'direito', '');
    v_ini := coalesce(nullif(m->>'inicio', '')::date, greatest(v_min, v_hoje));
    if v_mat is null or not exists (select 1 from tata_plus.profiles where matricula::text = v_mat and status = 'Ativo') then
      raise exception 'Colaborador ativo não encontrado: %', coalesce(v_mat, '(vazio)');
    end if;
    if not v_todas and not (v_mat = any(v_sub)) then
      raise exception 'Colaborador fora da sua equipe: %', v_mat;
    end if;
    if v_dir not in ('contrato', 'premio') then
      raise exception 'Direito desconhecido: %', v_dir;
    end if;
    if v_ini < v_min then
      raise exception 'Data % antes de % (mês fechado não muda).', to_char(v_ini, 'DD/MM/YYYY'), to_char(v_min, 'DD/MM/YYYY');
    end if;

    if v_dir = 'premio' then
      if jsonb_typeof(m->'detalhes'->'recebe') is distinct from 'boolean' then
        raise exception 'Informe se recebe prêmio (matrícula %).', v_mat;
      end if;
      v_det := jsonb_build_object('recebe', m->'detalhes'->'recebe');
    else
      v_vinc  := m->'detalhes'->>'vinculo';
      v_horas := nullif(m->'detalhes'->>'horas', '')::int;
      if v_vinc not in ('CLT', 'Aprendiz', 'Estágio', 'PJ') then
        raise exception 'Vínculo inválido: %', coalesce(v_vinc, '(vazio)');
      end if;
      if v_vinc = 'PJ' then
        v_horas := null;
      elsif v_horas is null or v_horas not in (210, 150) then
        raise exception 'Horas por mês devem ser 210 ou 150 (matrícula %).', v_mat;
      end if;
      v_det := jsonb_build_object('vinculo', v_vinc, 'horas', v_horas);
    end if;

    select * into v_ab from dp_rh.colaborador_direitos
     where matricula = v_mat and direito = v_dir and fim is null
     for update;

    if found and v_ab.detalhes = v_det then
      continue;
    elsif found and v_ab.inicio >= v_ini then
      if v_ab.inicio < v_min then
        raise exception 'O % vigente da matrícula % começa em mês fechado; use uma data a partir de %.', case v_dir when 'premio' then 'registro do prêmio' else 'contrato' end, v_mat, to_char(v_min, 'DD/MM/YYYY');
      end if;
      update dp_rh.colaborador_direitos set detalhes = v_det, inicio = v_ini where id = v_ab.id;
    else
      if found then
        update dp_rh.colaborador_direitos set fim = v_ini - 1 where id = v_ab.id;
      end if;
      insert into dp_rh.colaborador_direitos (matricula, direito, inicio, detalhes)
      values (v_mat, v_dir, v_ini, v_det);
    end if;
    v_n := v_n + 1;
  end loop;

  return jsonb_build_object('ok', true, 'gravadas', v_n);
end $$;

-- Se algo não bater, nada desta migration fica: sem registro de prêmio em Direitos, as telas mostram o mesmo de antes.
-- Depois, um ensaio com os dados de agora: registra quem recebe (nada muda), tira uma pessoa (só ela sai) e desfaz.
do $$
declare v jsonb; m jsonb; g jsonb; f jsonb; h jsonb; v_mes text; v_quem text; v_fec numeric; v_n integer;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select x.email from tata_plus.profiles x where x.perfil = 'admin' and x.status = 'Ativo' and x.email is not null order by x.matricula limit 1))::text, true);
  v := current_setting('folha.antes')::jsonb;
  select jsonb_agg(to_jsonb(x) - 'premio' order by x.matricula) into h from public.hc_direitos_listar() x;
  if v is distinct from jsonb_build_object('premiacao', tata_plus.folha_premiacao(), 'variavel', tata_plus.folha_premio_gorjeta(), 'fechamento', tata_plus.folha_fechamento(), 'gorjeta', tata_plus.folha_gorjeta(), 'direitos', h) then raise exception 'Mudou o que não devia.'; end if;
  v_mes := v -> 'premiacao' ->> 'competencia';
  begin
    v_n := fechamento_folha.registrar_direito_premio(v_mes);
    if v_n <> (select count(distinct x ->> 'matricula') from jsonb_array_elements(v -> 'premiacao' -> 'pessoas') x join tata_plus.profiles p on p.matricula = x ->> 'matricula' and p.status = 'Ativo')
       or v - 'direitos' is distinct from jsonb_build_object('premiacao', tata_plus.folha_premiacao(), 'variavel', tata_plus.folha_premio_gorjeta(), 'fechamento', tata_plus.folha_fechamento(), 'gorjeta', tata_plus.folha_gorjeta()) then raise exception 'O ensaio não saiu como devia: registrar quem recebe.'; end if;
    select d.matricula into v_quem from dp_rh.colaborador_direitos d where d.direito = 'premio' order by 1 limit 1;
    if v_quem is not null and v -> 'premiacao' -> 'editar' = 'true' then
      update dp_rh.colaborador_direitos d set detalhes = '{"recebe": false}' where d.direito = 'premio' and d.matricula = v_quem;
      m := tata_plus.folha_premiacao(); g := tata_plus.folha_premio_gorjeta(); f := tata_plus.folha_fechamento();
      select coalesce(sum((x ->> 'premio')::numeric), 0) into v_fec from jsonb_array_elements(v -> 'fechamento' -> 'pessoas') x where x ->> 'matricula' = v_quem;
      if m -> 'pessoas' is distinct from (select jsonb_agg(x order by n) from jsonb_array_elements(v -> 'premiacao' -> 'pessoas') with ordinality k(x, n) where x ->> 'matricula' <> v_quem)
         or (select jsonb_agg(x order by n) from jsonb_array_elements(g -> 'linhas') with ordinality k(x, n) where x ->> 'matricula' <> v_quem or x ->> 'competencia' <> v_mes)
              is distinct from (select jsonb_agg(x order by n) from jsonb_array_elements(v -> 'variavel' -> 'linhas') with ordinality k(x, n) where x ->> 'matricula' <> v_quem or x ->> 'competencia' <> v_mes)
         or exists (select 1 from jsonb_array_elements(g -> 'linhas') x where x ->> 'matricula' = v_quem and x ->> 'competencia' = v_mes and ((x ->> 'premio')::numeric > 0 or (x ->> 'pontos')::numeric > 0))
         or (select sum((x ->> 'total')::numeric) from jsonb_array_elements(v -> 'fechamento' -> 'pessoas') x) - (select sum((x ->> 'total')::numeric) from jsonb_array_elements(f -> 'pessoas') x) is distinct from v_fec then raise exception 'O ensaio não saiu como devia: tirar uma pessoa.'; end if;
    end if;
    raise exception using errcode = 'ENSA1', message = 'desfaz';
  exception when sqlstate 'ENSA1' then null;
  end;
  if exists (select 1 from dp_rh.colaborador_direitos d where d.direito = 'premio') then raise exception 'O ensaio não foi desfeito.'; end if;
  if exists (select 1 from pg_proc x where x.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', x.oid, 'execute') or has_function_privilege('authenticated', x.oid, 'execute')))
     or exists (select 1 from pg_proc x where x.pronamespace = 'public'::regnamespace and x.proname like 'hc_direitos%' and (has_function_privilege('anon', x.oid, 'execute') or not has_function_privilege('authenticated', x.oid, 'execute')))
     or has_table_privilege('authenticated', 'dp_rh.colaborador_direitos', 'select') or has_table_privilege('anon', 'dp_rh.colaborador_direitos', 'select') then raise exception 'Acesso errado nas funções ou na tabela.'; end if;
  perform set_config('request.jwt.claims', '', true), set_config('folha.antes', '', false);
end $$;
