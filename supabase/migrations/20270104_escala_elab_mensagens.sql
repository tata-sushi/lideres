-- Escala › Elaboração: as mensagens de erro deixam de falar "rascunho" (na tela o nome agora é escala).
-- Só o texto das mensagens muda; a lógica das funções é a mesma.
do $$
declare f record; v text;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'tata_plus' and p.proname in ('escala_elab_salvar', 'escala_elab_programar') loop
    v := pg_get_functiondef(f.oid);
    v := replace(v, 'Rascunho não encontrado.', 'Escala não encontrada.');
    v := replace(v, 'Rascunho de outra regra.', 'Escala de outra regra.');
    execute v;
  end loop;
end $$;
