-- Escala › Elaboração: o Compartilhar passa a aceitar a célula "Sem controle de ponto" ({ s:'SP' }):
-- dia de trabalho sem horário (liderança). Grava o dia como programado, sem marcações e sem folga —
-- na Programação aparece como "Liderança". O resto da função é o mesmo.
do $$
declare v text; n text;
begin
  v := pg_get_functiondef('tata_plus.escala_elab_programar(bigint, boolean)'::regprocedure);
  if position('if s = ''SP'' then' in v) > 0 then return; end if;
  n := replace(v, E'      if s = ''T'' then\n', E'      if s = ''SP'' then\n        null;   -- sem controle de ponto: dia programado, sem horário\n      elsif s = ''T'' then\n');
  if n = v then raise exception 'escala_elab_programar: trecho não encontrado'; end if;
  execute n;
end $$;
