-- Folha de Pagamento › Premiação: os meses importados passam a mostrar os indicadores de cada pessoa, e não só o valor pago. Roteiro: git-claude/folha-base-de-dados.md (Etapas 4 e 6).
-- Pedido do usuário (30/12/2026). O detalhe fica em premio_mes, a mesma tabela que guarda o do mês fechado aqui. Este arquivo não traz dado de pessoa: quem importa a planilha grava depois.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que a aba mostra hoje: o mês aberto e o último importado.
do $$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'tata_plus.folha_premiacao(text)'::regprocedure) <> '9b5bff1fe2857e42c6c44e0e5107f665' then
    raise exception 'Mudou no banco: folha_premiacao. Rever este arquivo antes de aplicar.';
  end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', jsonb_build_object('aberto', tata_plus.folha_premiacao(), 'importado', (select tata_plus.folha_premiacao(max(r.competencia)) from fechamento_folha.resultado_mes r
            where r.competencia < '2027-01' and r.ponto_premio > 0 having max(r.competencia) is not null))::text, false);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- De onde saiu o prêmio de cada pessoa em cada unidade: a foto do mês fechado aqui ou o que veio da planilha.
create table if not exists fechamento_folha.premio_mes (
  competencia    text not null,
  matricula      text not null,
  unidade        text not null,
  cheio          numeric(14,2) not null,              -- pontos × valor do ponto
  descontos      numeric(14,2) not null,
  bonus          numeric(14,2) not null,
  zerado_por     text,
  metas          jsonb not null,                      -- resultado final de cada meta, automático ou marcado, com valor e detalhe
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, unidade),
  foreign key (competencia, matricula, unidade) references fechamento_folha.resultado_mes (competencia, matricula, unidade)
);
alter table fechamento_folha.premio_mes enable row level security;
create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.premio_mes for each row execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.premio_mes for each statement execute function fechamento_folha.travar_mes_fechado();
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.premio_mes for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.premio_mes for each row execute function registro.registrar_movimentacao('competencia', 'matricula', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.premio_mes for each statement execute function registro.registrar_truncate();
revoke all on fechamento_folha.premio_mes from public, anon, authenticated;

-- Mês importado: não há regra gravada, então cada indicador vem inteiro em metas, com ordem, nome, tipo (desconto, bonus), resultado (ok, nao, zera), valor em R$ e detalhe.
-- Só entra se fechar ao centavo com o que foi pago. Confere no fim da gravação, para dar para acertar o valor pago e o detalhe juntos.
create or replace function fechamento_folha.conferir_premio_importado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare
  f      fechamento_folha.premio_mes%rowtype;
  r      fechamento_folha.resultado_mes%rowtype;
  s      record;
  v_erro text;
begin
  select * into f from fechamento_folha.premio_mes x where x.competencia = new.competencia and x.matricula = new.matricula and x.unidade = new.unidade;
  if not found then return null; end if;              -- sem detalhe ainda, ou apagado na mesma gravação
  select * into r from fechamento_folha.resultado_mes x where x.competencia = new.competencia and x.matricula = new.matricula and x.unidade = new.unidade;
  if jsonb_typeof(f.metas) <> 'array' then raise exception 'Prêmio de %, matrícula %, %: os indicadores precisam vir em uma lista.', new.competencia, new.matricula, new.unidade; end if;

  select count(*) as n, count(distinct x.nome) as nomes, coalesce(bool_or(x.resultado = 'zera'), false) as zera, string_agg(concat_ws(' ', x.nome, x.detalhe), ' ') as textos,
         bool_or((x.nome <> '' and x.nome = btrim(x.nome) and x.ordem >= 1 and x.valor >= 0 and x.valor = round(x.valor, 2) and (x.tipo, x.resultado) in (('desconto', 'ok'), ('desconto', 'nao'), ('desconto', 'zera'), ('bonus', 'ok'), ('bonus', 'nao'))) is not true) as incompleto,
         bool_or(x.valor > 0 and (x.tipo, x.resultado) not in (('desconto', 'nao'), ('bonus', 'ok'))) as sobrando,
         coalesce(sum(x.valor) filter (where x.tipo = 'desconto'), 0) as descontos, coalesce(sum(x.valor) filter (where x.tipo = 'bonus'), 0) as bonus
    into s from jsonb_to_recordset(f.metas) x(ordem integer, nome text, tipo text, resultado text, valor numeric, detalhe text);

  v_erro := case
    when s.incompleto                                     then 'em algum indicador, falta ou não vale a ordem, o nome, o tipo, o resultado ou o valor, que tem no máximo duas casas'
    when s.n <> s.nomes                                   then 'há indicador repetido'
    when s.sobrando                                       then 'só o desconto não cumprido e o bônus atingido têm valor'
    when s.descontos <> f.descontos                       then 'os indicadores somam ' || s.descontos || ' de desconto, e não ' || f.descontos
    when s.bonus <> f.bonus                               then 'os indicadores somam ' || s.bonus || ' de bônus, e não ' || f.bonus
    when f.cheio < 0 or btrim(f.zerado_por) = ''          then 'o prêmio cheio não pode ser negativo, e zerado_por é nulo ou traz o motivo'
    when s.zera and f.zerado_por is null                  then 'há indicador que faz perder tudo, e falta o motivo em zerado_por'
    when concat_ws(' ', f.zerado_por, s.textos) ~ 'R\$'   then 'os textos não podem ter valor em R$: eles aparecem para quem não vê valores'
    when r.premio is distinct from case when f.zerado_por is null then round(greatest(0, f.cheio - f.descontos + f.bonus) * r.dias / r.dias_periodo, 2) else 0 end
                                                          then 'a conta do detalhe não dá o prêmio pago, que é ' || coalesce(r.premio::text, 'vazio')
  end;
  if v_erro is not null then raise exception 'Prêmio de %, matrícula %, %: %.', new.competencia, new.matricula, new.unidade, v_erro; end if;
  return null;
end $$;
revoke all on function fechamento_folha.conferir_premio_importado() from public, anon, authenticated;

create constraint trigger conferir_premio_importado after insert or update on fechamento_folha.premio_mes
  deferrable initially deferred for each row when (new.competencia < '2027-01') execute function fechamento_folha.conferir_premio_importado();
create constraint trigger conferir_premio_importado after update on fechamento_folha.resultado_mes
  deferrable initially deferred for each row when (new.competencia < '2027-01' and (old.premio, old.dias, old.dias_periodo) is distinct from (new.premio, new.dias, new.dias_periodo))
  execute function fechamento_folha.conferir_premio_importado();

-- A de antes, com os indicadores dos meses importados. detalhado falso = o mês só tem o valor pago.
create or replace function tata_plus.folha_premiacao(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas   boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub     text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor   boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  v_calc    boolean;                                  -- falso: mês importado, com o que a planilha trouxe
  v_det     boolean;                                  -- há o detalhe de cada pessoa para mostrar
  v_aberta  boolean;
  v_ano     integer;
  v_pessoas jsonb;
  v_unid    jsonb;
  v_meses   jsonb;
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_calc   := c.competencia >= '2027-01';
  v_aberta := fechamento_folha.etapa_aberta(c.competencia, 'premiacao');
  v_ano    := left(c.competencia, 4)::integer;

  with importado as materialized (                    -- antes de 2027: quem tinha ponto de prêmio ou recebeu
    select r.* from fechamento_folha.resultado_mes r where r.competencia < '2027-01' and (r.ponto_premio > 0 or r.premio > 0)
  ),
  foto as materialized (                              -- o detalhe da planilha, quando já foi gravado
    select f.* from fechamento_folha.premio_mes f where not v_calc and f.competencia = c.competencia
  ),
  indicador as materialized (                         -- um número por indicador do departamento: é ele que liga a coluna à pessoa
    select i.matricula, i.unidade, i.departamento, x.*, dense_rank() over (order by i.unidade, i.departamento, x.nome, x.tipo) as id
      from importado i
      join foto f on f.matricula = i.matricula and f.unidade = i.unidade
      cross join lateral jsonb_to_recordset(f.metas) x(ordem integer, nome text, tipo text, resultado text, valor numeric, detalhe text)
     where i.competencia = c.competencia
  ),
  gente as materialized (
    select * from fechamento_folha.premio_pessoa(c.competencia) where v_calc
    union all
    select i.matricula, i.nome, i.unidade, i.departamento, i.cargo, i.ponto_premio, i.admissao, i.demissao, i.dias, i.dias_periodo, f.cheio, f.descontos, f.bonus, i.premio, f.zerado_por, false,
           coalesce((select jsonb_agg(jsonb_build_object('meta_id', x.id, 'resultado', x.resultado, 'manual', null, 'detalhe', x.detalhe, 'valor', x.valor) order by x.ordem, x.id)
                       from indicador x where x.matricula = i.matricula and x.unidade = i.unidade), '[]')
      from importado i left join foto f on f.matricula = i.matricula and f.unidade = i.unidade where i.competencia = c.competencia
  ),
  coluna as (                                         -- as metas da regra ou, no mês importado, os indicadores da planilha
    select x.unidade, x.departamento, x.id, x.nome, x.descricao, x.nivel, x.tipo, x.valor, x.automatica, x.ordem from fechamento_folha.premio_metas x where x.competencia = c.competencia
    union all
    select x.unidade, x.departamento, x.id, x.nome, null, null, x.tipo, null, null, min(x.ordem) from indicador x group by x.unidade, x.departamento, x.id, x.nome, x.tipo
  ),
  metas as (                                          -- todos os departamentos com alguém no prêmio, mesmo sem meta
    select d.unidade, d.departamento,
           coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nome', m.nome, 'descricao', m.descricao, 'nivel', m.nivel, 'tipo', m.tipo, 'valor', case when v_valor or m.tipo = 'desconto' then m.valor end,
                                                 'automatica', m.automatica, 'ordem', m.ordem) order by m.ordem, m.id) filter (where m.id is not null), '[]') as metas
      from (select g.unidade, g.departamento from gente g union select x.unidade, x.departamento from coluna x) d
      left join coluna m on m.unidade = d.unidade and m.departamento = d.departamento
     group by d.unidade, d.departamento
  )
  select (select coalesce(jsonb_agg(case when v_valor then to_jsonb(g) else to_jsonb(g) || jsonb_build_object('cheio', null, 'descontos', null, 'bonus', null, 'premio', null,
                    'metas', (select coalesce(jsonb_agg(x || '{"valor": null}' order by n), '[]') from jsonb_array_elements(g.metas) with ordinality k(x, n))) end order by g.nome, g.unidade, g.matricula), '[]')
            from gente g where v_todas or g.matricula = any(v_sub)),
         (select coalesce(jsonb_agg(jsonb_build_object('unidade', r.unidade, 'valor_ponto', case when v_valor then r.valor_ponto end, 'pct_min', r.pct_min, 'pct_max', r.pct_max, 'pedidos', f.pedidos,
                    'departamentos', (select coalesce(jsonb_agg(jsonb_build_object('departamento', t.departamento, 'metas', t.metas) order by t.departamento), '[]') from metas t where t.unidade = r.unidade)) order by r.unidade), '[]')
            from (select x.unidade, x.valor_ponto, x.pct_min, x.pct_max from fechamento_folha.premio_regras x where x.competencia = c.competencia
                  union all select distinct i.unidade, null::numeric, null::numeric, null::numeric from importado i where i.competencia = c.competencia) r
            left join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = r.unidade),
         (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
            from fechamento_folha.competencias k where k.competencia >= '2027-01' or k.competencia in (select i.competencia from importado i)),
         v_calc or exists (select 1 from foto)
    into v_pessoas, v_unid, v_meses, v_det;
  if not v_calc and v_unid = '[]' then raise exception 'O prêmio deste mês ainda não foi importado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor, 'calculado', v_calc, 'detalhado', v_det,
    'editar',       v_aberta and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio'), false),
    'editar_regra', v_aberta and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-regra-premio'), false),
    'meses', v_meses,
    'limites', (select jsonb_build_object('faltas_zera', r.faltas_zera, 'atestados_desconta', r.atestados_desconta, 'atestados_zera', r.atestados_zera)
                  from fechamento_folha.premio_regras r where r.competencia = c.competencia limit 1),
    'unidades', v_unid,
    'orcamento', (select coalesce(jsonb_agg(jsonb_build_object('competencia', q.competencia, 'unidade', q.unidade, 'orcado', q.orcado, 'minimo', q.minimo, 'maximo', q.maximo) order by q.competencia, q.unidade), '[]')
                    from fechamento_folha.meta_pedidos q where left(q.competencia, 4)::integer between v_ano - 1 and v_ano + 1),
    'pessoas', v_pessoas,
    'pendencias', (select coalesce(jsonb_agg(to_jsonb(p) order by p.tipo, p.nome), '[]')
                     from fechamento_folha.pendencias_premio(c.competencia, case when not v_todas then v_sub end) p where v_calc and not c.fechada));
end $$;

-- Se algo não bater, nada desta migration fica: a aba continua igual enquanto não há detalhe gravado.
-- Depois, um ensaio com um detalhe inventado para quem recebeu no último mês importado: grava, lê, compara e desfaz.
do $$
declare v jsonb; m jsonb; v_mes text; v_n integer;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  v := current_setting('folha.antes')::jsonb;
  if tata_plus.folha_premiacao() is distinct from v -> 'aberto' || '{"detalhado": true}' then raise exception 'O mês aberto mudou.'; end if;
  v_mes := v -> 'importado' ->> 'competencia';
  if v_mes is not null and not exists (select 1 from fechamento_folha.premio_mes f where f.competencia = v_mes) then
    if tata_plus.folha_premiacao(v_mes) is distinct from v -> 'importado' || '{"detalhado": false}' then raise exception 'O mês importado mudou.'; end if;
    begin
      insert into fechamento_folha.premio_mes (competencia, matricula, unidade, cheio, descontos, bonus, metas)
      select r.competencia, r.matricula, r.unidade, r.premio + 10, 10, 0, '[{"ordem": 1, "nome": "Ensaio", "tipo": "desconto", "resultado": "nao", "valor": 10}, {"ordem": 2, "nome": "Outro", "tipo": "bonus", "resultado": "nao", "valor": 0}]'
        from fechamento_folha.resultado_mes r where r.competencia = v_mes and r.premio > 0 and r.dias = r.dias_periodo;
      get diagnostics v_n = row_count;
      set constraints all immediate;
      m := tata_plus.folha_premiacao(v_mes);
      if (m ->> 'detalhado' = 'true' and (select count(*) = v_n and sum((p ->> 'descontos')::numeric) = 10 * v_n from jsonb_array_elements(m -> 'pessoas') p where jsonb_array_length(p -> 'metas') = 2)
          and (select jsonb_agg(p - '{cheio,descontos,bonus,metas}'::text[] order by n) from jsonb_array_elements(m -> 'pessoas') with ordinality k(p, n))
            = (select jsonb_agg(p - '{cheio,descontos,bonus,metas}'::text[] order by n) from jsonb_array_elements(v -> 'importado' -> 'pessoas') with ordinality k(p, n))) is not true then
        raise exception 'O detalhe do ensaio não apareceu como devia.';
      end if;
      raise exception using errcode = 'ENSA1', message = 'desfaz';
    exception when sqlstate 'ENSA1' then null;
    end;
    if exists (select 1 from fechamento_folha.premio_mes f where f.competencia = v_mes) then raise exception 'O ensaio não foi desfeito.'; end if;
  end if;
  perform set_config('request.jwt.claims', '', true), set_config('folha.antes', '', false);
end $$;
