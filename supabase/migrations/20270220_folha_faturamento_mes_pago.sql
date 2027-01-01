-- Folha de Pagamento, Faturamento: mês já pago não pode mais ser lançado pela página. É o mesmo critério da gorjeta: mês com resultado importado já foi pago.
-- A página aceitava gravar em qualquer mês de janeiro/2024 em diante, porque nenhum deles está marcado como fechado. Nenhum valor muda, e nenhum mês é fechado.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que a aba recebe hoje.
do $antes$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('tata_plus.folha_faturamento()', '0792575a65c8c1b700c8c83688278240'), ('tata_plus.folha_faturamento_salvar(text,text,jsonb)', '0a314dcbe2a81f0019d25bd2a7c11635')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.faturamento', md5(tata_plus.folha_faturamento()::text), true);
  perform set_config('folha.linhas', (select coalesce(md5(string_agg(to_jsonb(f)::text, '|' order by f.competencia, f.unidade)), 'nada') from fechamento_folha.faturamento_mes f), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- Mês que a página pode lançar no Faturamento: aberto e ainda não pago. Com a etapa Gorjeta concluída, continua podendo: quem barra serviço, repique e retenção é a própria gravação.
create function fechamento_folha.faturamento_lancavel(p_competencia text)
returns boolean
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select exists (select 1 from fechamento_folha.competencias c where c.competencia = p_competencia and c.competencia >= '2024-01' and not c.fechada)
     and not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = p_competencia and r.origem = 'importado');
$$;
revoke all on function fechamento_folha.faturamento_lancavel(text) from public, anon, authenticated, service_role;

-- A de antes, recusando o mês já pago.
create or replace function tata_plus.folha_faturamento_salvar(p_competencia text, p_unidade text, p_dados jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_campos constant text[] := array['bruto', 'liquido', 'salao', 'servico', 'repique', 'retencao', 'pedidos'];
  v_k text;
  f   fechamento_folha.faturamento_mes%rowtype;
begin
  if not tata_plus.pode_botao('governanca-kpis-rh-folha::lancar-faturamento') then
    raise exception 'Você não tem permissão para lançar o faturamento.' using errcode = '42501';
  end if;
  if not tata_plus.pode_ver_valores('folha') then       -- sem ver os valores, gravaria às cegas
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if p_unidade is null or p_unidade not in ('Itaim', 'Pinheiros', 'Poke - Pinheiros') then
    raise exception 'Unidade inválida.';
  end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' or p_dados = '{}'::jsonb then
    raise exception 'Nenhum campo para gravar.';
  end if;
  for v_k in select jsonb_object_keys(p_dados) loop
    if not v_k = any(v_campos) then raise exception 'Campo inválido: %.', v_k; end if;
    if p_unidade = 'Poke - Pinheiros' and v_k in ('salao', 'servico', 'repique', 'retencao') then
      raise exception 'O Poke não tem salão, serviço, repique nem retenção.';
    end if;
  end loop;
  if not fechamento_folha.competencia_aberta(p_competencia) then
    raise exception 'O mês está fechado ou não existe.';
  end if;
  if not fechamento_folha.faturamento_lancavel(p_competencia) then
    raise exception 'Este mês já foi pago e não pode mais ser alterado.';
  end if;
  -- serviço, repique e retenção mudam a gorjeta: não mudam com a etapa concluída
  if p_dados ?| array['servico', 'repique', 'retencao'] and exists (
       select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'gorjeta' and e.concluida) then
    raise exception 'A etapa Gorjeta deste mês está concluída. Reabra para mudar serviço, repique ou retenção.';
  end if;

  insert into fechamento_folha.faturamento_mes as t (competencia, unidade, bruto, liquido, salao, servico, repique, retencao_pct, pedidos)
  values (p_competencia, p_unidade, (p_dados->>'bruto')::numeric, (p_dados->>'liquido')::numeric, (p_dados->>'salao')::numeric, (p_dados->>'servico')::numeric,
          (p_dados->>'repique')::numeric, (p_dados->>'retencao')::numeric, (p_dados->>'pedidos')::integer)
  on conflict (competencia, unidade) do update set
    bruto        = case when p_dados ? 'bruto'    then excluded.bruto        else t.bruto end,
    liquido      = case when p_dados ? 'liquido'  then excluded.liquido      else t.liquido end,
    salao        = case when p_dados ? 'salao'    then excluded.salao        else t.salao end,
    servico      = case when p_dados ? 'servico'  then excluded.servico      else t.servico end,
    repique      = case when p_dados ? 'repique'  then excluded.repique      else t.repique end,
    retencao_pct = case when p_dados ? 'retencao' then excluded.retencao_pct else t.retencao_pct end,
    pedidos      = case when p_dados ? 'pedidos'  then excluded.pedidos      else t.pedidos end
  returning * into f;
  if f.liquido > f.bruto then raise exception 'O líquido não pode ser maior que o bruto.'; end if;
  if f.salao > f.liquido then raise exception 'O líquido do salão não pode ser maior que o líquido total.'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- A de antes, com lancaveis: os meses que a janela de lançar pode oferecer.
create or replace function tata_plus.folha_faturamento()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_valor boolean := tata_plus.pode_ver_valores('folha');
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    've_valores', v_valor,
    'meses', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim, 'fechada', c.fechada) order by c.competencia), '[]'::jsonb)
                from fechamento_folha.competencias c where c.competencia >= '2024-01'),
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim) order by c.competencia), '[]'::jsonb)
                    from fechamento_folha.competencias c where fechamento_folha.faturamento_lancavel(c.competencia)),
    'meses_anteriores', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim) order by c.competencia), '[]'::jsonb)
                           from fechamento_folha.competencias c where c.competencia < '2024-01'),
    'numeros', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'competencia', x.competencia, 'unidade', x.unidade, 'pedidos', x.pedidos, 'retencao', x.retencao_pct,
               'pct', round(x.serv / nullif(x.salao, 0) * 100, 2),
               'bruto',    case when v_valor then x.bruto end,
               'liquido',  case when v_valor then x.liquido end,
               'salao',    case when v_valor then x.salao end,
               'servico',  case when v_valor then x.serv end,
               'servMes',  case when v_valor then x.servico end,
               'repique',  case when v_valor then x.repique end,
               'servRep',  case when v_valor then x.serv + coalesce(x.repique, 0) end,
               'total',    case when v_valor then round((x.serv + coalesce(x.repique, 0)) * (1 - x.retencao_pct / 100), 2) end)
             order by x.competencia, x.unidade), '[]'::jsonb)
        from (select f.*,
                     -- serviço do mês informado; se não houver, a soma dos dias lançados na Gorjeta
                     coalesce(f.servico, (select sum(g.valor) from fechamento_folha.gorjeta_dia g
                                           where g.unidade = f.unidade and g.data between c.inicio and c.fim)) as serv
                from fechamento_folha.faturamento_mes f
                join fechamento_folha.competencias c using (competencia)
               -- mês em que ninguém lançou nada (só a retenção copiada do anterior) não aparece: a aba abre no último mês com números
               where num_nonnulls(f.bruto, f.liquido, f.salao, f.servico, f.repique, f.pedidos, f.provisao) > 0
                  or f.retencao_pct is distinct from (select a.retencao_pct from fechamento_folha.faturamento_mes a
                                                       where a.unidade = f.unidade and a.competencia < f.competencia and a.retencao_pct is not null order by a.competencia desc limit 1)) x));
end $$;

-- A aba tem de sair igual, só com a lista nova. Nenhum mês pago pode estar nela, e a gravação em um deles tem de ser recusada, sem mudar nada.
do $depois$
declare v_mes text; v_erro text; f jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  f := tata_plus.folha_faturamento();
  if md5((f - 'lancaveis')::text) is distinct from current_setting('folha.faturamento') then raise exception 'A aba mudou. Nada foi aplicado.'; end if;
  if exists (select 1 from jsonb_array_elements(f -> 'lancaveis') l join fechamento_folha.resultado_mes r on r.competencia = l ->> 'competencia' and r.origem = 'importado') then raise exception 'Há mês já pago na lista. Nada foi aplicado.'; end if;
  select max(r.competencia) into v_mes from fechamento_folha.resultado_mes r where r.origem = 'importado';
  if v_mes is not null then
    begin
      perform tata_plus.folha_faturamento_salvar(v_mes, 'Itaim', '{"pedidos": 1}');
      v_erro := 'aceitou gravar em mês já pago';
      raise exception using errcode = 'ENSA1', message = 'desfaz';
    exception when sqlstate 'ENSA1' then null;
              when raise_exception then if sqlerrm <> 'Este mês já foi pago e não pode mais ser alterado.' then v_erro := sqlerrm; end if;
    end;
  end if;
  if v_erro is not null then raise exception 'O ensaio não saiu como devia: %. Nada foi aplicado.', v_erro; end if;
  perform set_config('request.jwt.claims', '', true);
  if (select coalesce(md5(string_agg(to_jsonb(q)::text, '|' order by q.competencia, q.unidade)), 'nada') from fechamento_folha.faturamento_mes q) is distinct from current_setting('folha.linhas') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
  if has_function_privilege('authenticated', 'fechamento_folha.faturamento_lancavel(text)', 'execute') or exists (select 1 from unnest(array['tata_plus.folha_faturamento()', 'tata_plus.folha_faturamento_salvar(text,text,jsonb)']) x(nome) where has_function_privilege('anon', x.nome, 'execute') or not has_function_privilege('authenticated', x.nome, 'execute')) then raise exception 'Acesso errado nas funções. Nada foi aplicado.'; end if;
end $depois$;
