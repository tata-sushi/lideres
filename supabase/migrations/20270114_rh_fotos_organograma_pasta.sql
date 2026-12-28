-- Agente semanal "Fotos pendentes Organograma" (cron rh-fotos-organograma-semanal, segunda 9h).
-- As fotos do bucket "avatares" passaram de <matricula>.<ext> (raiz) para <matricula>/<arquivo>
-- (uma pasta por matrícula). O agente só olhava a raiz e passou a listar quase todos os ativos
-- como sem foto. Agora conta as duas formas: pasta com o número da matrícula ou arquivo na raiz.
create or replace function tata_plus.rh_sync_card_fotos_organograma()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'tata_kanban', 'tata_plus', 'storage', 'public'
as $function$
declare
  v_quadro  uuid := '08b636b2-7daf-444b-950a-8255e3049e5f';
  v_coluna  uuid := '9fcd0549-01a3-4f0c-b964-0bb2a5d61924';   -- "Outros"
  v_igor    text := '24332';
  v_criador text := '7';
  v_etq     uuid;
  v_novo    uuid;
  v_lista   text;
  v_n       int;
  v_titulo  text;
  v_semana  text := to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM');
begin
  with com_foto as (
    -- pasta por matrícula (<matricula>/<arquivo>) ou arquivo antigo na raiz (<matricula>.<ext>)
    select distinct case when name like '%/%' then split_part(name,'/',1)
                         else split_part(name,'.',1) end as matricula
    from storage.objects where bucket_id='avatares'
  ), faltantes as (
    select p.matricula, p.nome, p.cargo, p.unidade
    from tata_plus.profiles p
    where p.status='Ativo' and p.matricula not in (select matricula from com_foto where matricula is not null)
    order by p.nome
  )
  select count(*),
         string_agg('• '||nome||' ('||matricula||') — '||coalesce(nullif(cargo,''),'?')||
                    case when coalesce(unidade,'')<>'' then ' · '||unidade else '' end, E'\n')
  into v_n, v_lista from faltantes;

  if coalesce(v_n,0) = 0 then
    return jsonb_build_object('pendentes',0,'novo_card',null,'acao','sem_pendencia');
  end if;

  select id into v_etq from tata_kanban.etiquetas
   where quadro_id=v_quadro and lower(nome)='outros' limit 1;
  if v_etq is null then
    insert into tata_kanban.etiquetas(quadro_id, nome, cor, ordem)
    values (v_quadro, 'Outros', '#6B7280', 0) returning id into v_etq;
  end if;

  v_novo := gen_random_uuid();
  v_titulo := 'Fotos pendentes Organograma - semana '||v_semana;

  insert into tata_kanban.cards(id, quadro_id, coluna_id, titulo, descricao, ordem, concluido, arquivado, criado_por)
  values (v_novo, v_quadro, v_coluna, v_titulo, v_lista,   -- descrição = só a lista
          (select coalesce(max(ordem),-1)+1 from tata_kanban.cards where coluna_id=v_coluna and not arquivado),
          false, false, v_criador);

  insert into tata_kanban.card_responsaveis(card_id, matricula) values (v_novo, v_igor);
  insert into tata_kanban.card_etiquetas(card_id, etiqueta_id) values (v_novo, v_etq);

  return jsonb_build_object('pendentes', v_n, 'novo_card', v_novo, 'acao','criado');
end $function$;
