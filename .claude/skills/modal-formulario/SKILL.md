---
name: modal-formulario
description: >-
  Modais e formulários do Portal Líderes (repo lideres, compliance/**), padrão
  único: o shell .overlay/.modal (centralizado, raio 14px, só o .modal-body rola,
  header com título e ✕ em SVG, footer fixo embaixo), os tipos (formulário/
  registro, confirmação de exclusão ou de ação no lugar de confirm(), detalhe só
  leitura, informação do botão "i", foto, modal largo), os campos .form-* (grupo,
  rótulo, input, select, textarea, linha de 2 colunas, obrigatório, erro no
  campo, dica, seção, checkbox, travado, upload), os botões do rodapé no sistema
  .btn (skill botoes) com loading .btn-spin + gerúndio, o banner .modal-error e o
  comportamento (abre com .open, fecha SÓ no ✕ — nem Esc, nem clique fora; o ✕
  trava enquanto o botão está "Salvando…"; resposta atrasada não mexe em modal
  reaberto; trava o scroll do fundo; z-index 300 e confirmação 400). Inclui
  o mapa de migração dos nomes antigos (.modal-overlay, .active, .modal-box,
  .btn-gerar, .f-*, .modal-input, .ev-field, prefixos adm-/benef-/mf-/ns-/ces-…).
  Catálogo visual (página de teste): git-claude/catalogo-modal.html. Use SEMPRE
  que for criar, editar ou padronizar um modal, popup, janela, diálogo de
  confirmação, formulário de registro/nova entrada/cadastro, campos de input/
  select/textarea, o botão de salvar/gerar de um modal, o carregando ou o erro de
  um modal; e quando o pedido falar em "modal", "formulário", "form", "novo
  registro", "cadastro", "campo", "confirmar exclusão", "confirm()", "popup",
  "overlay". NÃO cobre: o drawer "Sobre" (skill drawer-sobre), o carregamento de
  página (skill carregamento), o botão "i" dos cards (skill dashboards-kpi-graficos;
  o modal que ele abre usa o shell daqui) nem os IDs de acesso dos botões (skill
  controle-de-acessos-e-visibilidade).
---

# Modais e formulários — Portal Líderes

Um modal é **uma caixa centralizada sobre a página**, com título, corpo que rola e rodapé com a ação.
**Catálogo visual (página de teste): `git-claude/catalogo-modal.html`** — abra para ver cada tipo funcionando.
Página real mais próxima do padrão: `compliance/auditoria/paginas.html`.

> Esta skill substitui o `git-claude/readmemodal.md`. A papelaria e a manutenção, citadas antes como referência,
> **não** seguem o padrão: não use como modelo.

## Relação com as outras skills
- **`botoes`** — todo botão do modal é do sistema `.btn` (`.btn--primary`, `.btn--danger`, `.btn--danger-ghost`,
  `.btn--block`, `.btn-link`, `.btn-icon`) e o loading é o `.btn-spin` dela. Aqui só está como eles se arrumam no
  modal.
- **`carregamento`** — o overlay de página **não** aparece por causa de ação de modal. Dentro do modal o
  carregando é sempre o do botão.
- **`dashboards-kpi-graficos`** — o botão "i" (`.chart-info-btn`) é de lá; o modal de informação que ele abre usa
  **o shell desta skill** (seção 3.4).
- **`controle-de-acessos-e-visibilidade`** — `data-aba-id`/`data-botao-id` nos botões do modal (quem vê). Ortogonal
  ao visual.
- **`drawer-sobre`** — o painel lateral é outra coisa (z-index 300/301).

Tokens: `:root` do portal (`--surface #FFF`, `--bg #F4F4F4`, `--carbon #35383F`, `--citric #CFFF00`,
`--border #E2E2E2`, `--mid #555`, `--muted #999`, `--red #7A1A1A`, `--red-bg #FDEAEA`, `--radius 8px`).
Corpo em **DM Sans**; rótulos em **DM Mono**.

---

## 1. Regras fixas

| Regra | Valor |
|---|---|
| Abrir | classe **`.open`** no overlay (nunca `.active`, `.show`, `style.display`) |
| Fechar | **só no ✕**. **Esc não fecha** modal (nenhum listener de teclado para fechar) e **nunca** clicando fora (sem listener no overlay) |
| Enviando | enquanto um botão do modal está em loading (`.is-loading`: "Salvando…", "Enviando…"), **o ✕ não fecha** (trava em `closeModal`) |
| Resposta atrasada | a resposta de um envio antigo **não fecha nem trava** um modal reaberto (`modalGer`/`modalVivo`); se for erro, vira `avisar()` na tela para não se perder |
| Posição | **centralizado** em qualquer tela (`padding:20px` em volta). Sem bottom-sheet, sem handle |
| Cantos | **14px**, sempre (o `.modal` tem `overflow:hidden`; **só o `.modal-body` rola**) |
| Largura | `max-width:580px` (formulário) · `460px` (detalhe/info, `.modal--sm`) · `360px` (confirmação) · `860px` (`.modal--wide`) |
| Altura | `max-height:88vh` |
| z-index | modal **300** · confirmação **400** (acima do modal) · carregamento de página 500 |
| Scroll do fundo | trava ao abrir (`body.style.overflow='hidden'`); destrava só quando **nenhum** modal ficar aberto |
| Loading | no **botão**: `.is-loading` + `disabled` + texto em **gerúndio** (`Salvando…`) |
| Erro do servidor | banner **`.modal-error.show`** no rodapé, acima do botão. Nunca `alert()` para erro |
| Erro de campo | `.form-group.is-invalid` + `.form-error` embaixo do campo |
| Sucesso | fecha o modal, recarrega o que mudou e confirma com **`alert()`** curto (`setTimeout` de 50 ms, para fechar antes). Sem toast, sem faixa verde |
| Confirmar / excluir | **modal de confirmação** (seção 3.2). **Nunca** `confirm()` nem `prompt()` |
| Acessibilidade | `role="dialog" aria-modal="true" aria-labelledby="<id do título>"`; ✕ com `aria-label="Fechar"` |
| Vários modais na página | IDs únicos (`#ov-novo`, `#ov-editar`…), **mesmas** classes |

---

## 2. Shell (CSS + HTML)

```css
/* MODAL — skill modal-formulario */
.overlay { display: none; position: fixed; inset: 0; background: rgba(0,0,0,.5); z-index: 300; align-items: center; justify-content: center; padding: 20px; }
.overlay.open { display: flex; }
.modal { background: var(--surface); border-radius: 14px; width: 100%; max-width: 580px; max-height: 88vh; overflow: hidden; display: flex; flex-direction: column; animation: modalIn .22s ease; }
.modal--sm { max-width: 460px; }
.modal--wide { max-width: 860px; }
@keyframes modalIn { from { opacity: 0; transform: scale(.97) translateY(6px); } to { opacity: 1; transform: scale(1) translateY(0); } }
.modal-header { padding: 12px 20px; border-bottom: 1px solid var(--border); display: flex; align-items: center; justify-content: space-between; gap: 12px; background: var(--surface); flex-shrink: 0; }
.modal-eyebrow { font-family: 'DM Mono', monospace; font-size: 9px; letter-spacing: .8px; text-transform: uppercase; color: var(--muted); margin-bottom: 2px; }
.modal-title { font-size: 18px; font-weight: 700; color: var(--carbon); letter-spacing: -0.3px; }
.modal-close { width: 28px; height: 28px; background: none; border: none; padding: 0; display: flex; align-items: center; justify-content: center; cursor: pointer; flex-shrink: 0; }
.modal-close svg { width: 16px; height: 16px; stroke: var(--mid); fill: none; stroke-width: 2; stroke-linecap: round; transition: stroke .15s; }
.modal-close:hover svg { stroke: var(--carbon); }
.modal-body { padding: 14px 20px 4px; display: flex; flex-direction: column; gap: 12px; overflow-y: auto; -webkit-overflow-scrolling: touch; flex: 1 1 auto; }
.modal-footer { padding: 12px 20px 16px; border-top: 1px solid var(--border); display: flex; flex-direction: column; gap: 8px; background: var(--surface); flex-shrink: 0; }
.modal-footer-row { display: flex; gap: 8px; }
.modal-footer-row .btn { flex: 1; }
.modal-error { font-family: 'DM Mono', monospace; font-size: 10px; color: var(--red, #7A1A1A); background: var(--red-bg, #FDEAEA); border: 1px solid #FECACA; border-radius: var(--radius); padding: 7px 10px; display: none; }
.modal-error.show { display: block; }
```

```html
<div class="overlay" id="ov-novo" role="dialog" aria-modal="true" aria-labelledby="ov-novo-titulo">
  <div class="modal">
    <div class="modal-header">
      <div>
        <div class="modal-eyebrow">Novo registro</div>  <!-- opcional -->
        <div class="modal-title" id="ov-novo-titulo">Nova solicitação</div>
      </div>
      <button class="modal-close" onclick="closeModal('ov-novo')" aria-label="Fechar"><svg viewBox="0 0 24 24"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></button>
    </div>
    <div class="modal-body"><!-- campos (seção 4) --></div>
    <div class="modal-footer">
      <div class="modal-error" id="ov-novo-erro"></div>
      <button class="btn btn--primary btn--block" id="ov-novo-salvar" onclick="salvarNovo()">
        <span class="btn-spin"></span><span class="btn-label">Salvar</span>
      </button>
    </div>
  </div>
</div>
```

- **Eyebrow** é opcional (uma palavra de contexto: "Novo registro", "Editar", "Admissão"). O título é sempre o que
  a pessoa está fazendo ou vendo.
- O ✕ é **SVG 16px num botão de 28×28**. Nada de "×"/"✕" em texto, nem `.btn-icon` como fechar.
- Modal com abas internas (ex.: tipos de documento): as abas ficam no topo do `.modal-body`; o rodapé não muda.

---

## 3. Os tipos de modal

### 3.1 Formulário / registro
Shell da seção 2 + campos (seção 4). Rodapé:
- **uma ação** → `.btn.btn--primary.btn--block` (padrão);
- **duas ações do mesmo peso** (ex.: "Gerar PDF" e "Enviar para assinatura") → `.modal-footer-row` com dois
  `.btn--primary`, cada um com seu `.btn-spin`;
- **ação destrutiva secundária** (ex.: "Excluir vaga", "Remover agendamento") → `.btn.btn--danger-ghost.btn--block`
  **embaixo** da ação principal; ela abre a confirmação (3.2), nunca exclui direto;
- **não existe botão "Cancelar"**: quem cancela é o ✕;
- ação leve no corpo ("Selecionar todos", "Gerar para vários") → `.btn-link`.

Formulário em etapas: indicador "Etapa 1 de 3" como `.modal-eyebrow`; no rodapé `.modal-footer-row` com
"Voltar" (`.btn--primary`, some na 1ª etapa) e "Próximo"/"Salvar".

### 3.2 Confirmação (no lugar de `confirm()`)
Pequeno, centralizado, **z-index 400**, abre **por cima** de outro modal se precisar. Um botão de ação; fecha no ✕ (travado enquanto a ação roda).

```css
.confirm-overlay { display: none; position: fixed; inset: 0; background: rgba(0,0,0,.5); z-index: 400; align-items: center; justify-content: center; padding: 20px; }
.confirm-overlay.open { display: flex; }
.confirm-modal { position: relative; background: var(--surface); border-radius: 14px; width: 100%; max-width: 360px; max-height: 88vh; overflow: hidden; display: flex; flex-direction: column; animation: modalIn .2s ease; }
.confirm-close { position: absolute; top: 8px; right: 10px; width: 28px; height: 28px; background: none; border: none; padding: 0; display: flex; align-items: center; justify-content: center; cursor: pointer; }
.confirm-close svg { width: 16px; height: 16px; stroke: var(--mid); fill: none; stroke-width: 2; stroke-linecap: round; }
.confirm-body { padding: 24px 22px 4px; overflow-y: auto; text-align: center; }
.confirm-icon { width: 48px; height: 48px; border-radius: 50%; display: flex; align-items: center; justify-content: center; margin: 0 auto 14px; background: var(--red-bg); }
.confirm-icon svg { width: 24px; height: 24px; stroke: var(--red); fill: none; stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.confirm-title { font-size: 17px; font-weight: 700; color: var(--carbon); margin-bottom: 6px; }
.confirm-desc { font-size: 13px; color: var(--mid); line-height: 1.45; }
.confirm-desc strong { color: var(--carbon); }
.confirm-footer { padding: 18px 22px 20px; display: flex; gap: 8px; }
.confirm-footer .btn { flex: 1; }
.btn--danger .btn-spin { border-color: rgba(255,255,255,.35); border-top-color: #fff; }
```

```html
<div class="confirm-overlay" id="ov-confirmar" role="alertdialog" aria-modal="true" aria-labelledby="ov-confirmar-titulo">
  <div class="confirm-modal">
    <button class="confirm-close" onclick="closeModal('ov-confirmar')" aria-label="Fechar"><svg viewBox="0 0 24 24"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></button>
    <div class="confirm-body">
      <div class="confirm-icon"><svg viewBox="0 0 24 24"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6M14 11v6"/><path d="M9 6V4a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2"/></svg></div>
      <div class="confirm-title" id="ov-confirmar-titulo"></div>
      <div class="confirm-desc"></div>
    </div>
    <div class="confirm-footer">
      <button class="btn btn--danger" onclick="_confirmarClique(this)"><span class="btn-spin"></span><span class="btn-label">Confirmar</span></button>
    </div>
  </div>
</div>
```

- **Exclusão:** ícone de lixeira no círculo vermelho, título "Excluir …?", texto dizendo **o que** sai (em
  `<strong>`) e "Esta ação não pode ser desfeita.", botão `.btn--danger` ("Excluir" → "Excluindo…").
- **Ação** (concluir, enviar, aprovar): sem ícone, botão `.btn--primary`.
- **Pedir um dado** (o antigo `prompt()`): é um formulário 3.1 pequeno (`.modal--sm`), não uma confirmação.
- No lugar de `if (confirm('Excluir?')) excluir(id);` use `confirmar({...})` (seção 5). **Um** `#ov-confirmar` por página.

### 3.3 Detalhe (só leitura)
`.modal.modal--sm` com linhas rótulo/valor; rodapé com as ações do registro (copiar, reimprimir, enviar).

```css
.detail-row { display: flex; justify-content: space-between; gap: 16px; padding: 10px 0; border-bottom: 1px solid var(--border); }
.detail-row:last-child { border-bottom: none; }
.detail-label { font-family: 'DM Mono', monospace; font-size: 9px; letter-spacing: .8px; text-transform: uppercase; color: var(--muted); flex-shrink: 0; padding-top: 2px; }
.detail-value { font-size: 13px; color: var(--carbon); text-align: right; line-height: 1.4; }
.detail-footer-row { display: flex; align-items: center; justify-content: flex-end; gap: 8px; }
```
Copiar dá retorno **no próprio botão** (o ícone vira ✓ ou o texto vira "Copiado" por ~1,2 s), sem alert.

### 3.4 Informação (o modal do botão "i")
Mesmo shell, `.modal.modal--sm`, sem rodapé. Título = nome do gráfico; corpo = `.info-note` (texto à esquerda,
13px `--mid`) e, se houver, a tabela de regras. Abre com `.open` como os outros. (O botão "i" em si é da skill
`dashboards-kpi-graficos`.)

### 3.5 Foto
Shell padrão (520px), `.modal-body` sem padding com `<img>` `max-height:62vh; object-fit:contain`, e no rodapé a
navegação: `.btn-icon` anterior / contador DM Mono 11px / `.btn-icon` próxima. Setas ← → também navegam.

### 3.6 Modal largo
`.modal.modal--wide` (860px) para tabela dentro do modal ou formulário de muitas colunas. A tabela fica dentro do
`.modal-body` num wrapper com `overflow-x:auto`. Não crie outra largura por `style` inline.

---

## 4. Campos do formulário (.form-*)

```css
.form-group { display: flex; flex-direction: column; gap: 5px; }
.form-label { font-family: 'DM Mono', monospace; font-size: 9px; letter-spacing: .8px; text-transform: uppercase; color: var(--muted); }
.form-req { color: var(--red, #7A1A1A); margin-left: 2px; }
.form-input, .form-select, .form-textarea { font-family: 'DM Sans', sans-serif; font-size: 13px; border: 1px solid var(--border); border-radius: 6px; padding: 8px 10px; color: var(--carbon); background: var(--surface); outline: none; width: 100%; }
.form-input:focus, .form-select:focus, .form-textarea:focus { border-color: var(--carbon); }
.form-textarea { resize: vertical; min-height: 72px; }
.form-select { appearance: none; background: var(--surface) url("data:image/svg+xml,%3Csvg width='12' height='8' viewBox='0 0 12 8' fill='none' xmlns='http://www.w3.org/2000/svg'%3E%3Cpath d='M1 1L6 7L11 1' stroke='%23555' stroke-width='1.5' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E") no-repeat right 12px center; padding-right: 32px; }
.form-row { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.form-hint { font-size: 11px; color: var(--muted); line-height: 1.4; }
.form-error { font-size: 11px; color: var(--red, #7A1A1A); display: none; }
.form-group.is-invalid .form-input, .form-group.is-invalid .form-select, .form-group.is-invalid .form-textarea { border-color: var(--red, #7A1A1A); }
.form-group.is-invalid .form-error { display: block; }
.form-input.is-locked, .form-input[readonly] { background: var(--bg); color: var(--mid); cursor: not-allowed; }
.form-section { font-family: 'DM Mono', monospace; font-size: 9px; letter-spacing: .8px; text-transform: uppercase; color: var(--mid); display: flex; align-items: center; gap: 8px; margin-top: 4px; }
.form-section::after { content: ""; flex: 1; height: 1px; background: var(--border); }
.form-check { display: flex; align-items: center; gap: 8px; font-size: 13px; color: var(--carbon); cursor: pointer; }
.form-check input { width: 16px; height: 16px; accent-color: var(--carbon); margin: 0; }
.form-drop { border: 1px dashed var(--border); border-radius: var(--radius); padding: 18px; text-align: center; font-size: 12px; color: var(--mid); background: var(--bg); cursor: pointer; }
.form-drop.is-over { border-color: var(--carbon); background: var(--surface); }
.form-files { display: flex; flex-direction: column; gap: 6px; }
.form-file { display: flex; align-items: center; justify-content: space-between; gap: 8px; font-size: 12px; color: var(--carbon); padding: 6px 10px; border: 1px solid var(--border); border-radius: 6px; }
@media (max-width: 480px) { .form-row { grid-template-columns: 1fr; } }
```

| Elemento | Regra |
|---|---|
| `.form-group` | rótulo em cima, controle embaixo, `gap:5px`; os grupos ficam no `.modal-body` (`gap:12px`) |
| `.form-label` | DM Mono 9px uppercase `--muted`; sempre com `for=` apontando para o campo |
| Obrigatório | `<span class="form-req">*</span>` no fim do rótulo + validação no JS (seção 5) |
| `.form-input/.form-select/.form-textarea` | DM Sans 13px, borda 1px `--border`, raio 6px, `padding:8px 10px`; foco = borda carbon |
| `.form-row` | **grid de 2 colunas** (dois campos lado a lado); vira 1 coluna até 480px. Não use `.form-row` como "um campo" |
| `.form-hint` | dica curta embaixo do campo (11px `--muted`) |
| `.form-error` | mensagem do campo (11px vermelho), aparece com `.is-invalid` no grupo |
| `.form-section` | divisor com título entre blocos de campos |
| `.form-check` | checkbox/rádio com texto ao lado (`accent-color` carbon) |
| Travado | `readonly` + `.is-locked` (fundo `--bg`, texto `--mid`) |
| Data / período | `type="date"`; período = dois campos numa `.form-row` ("De" / "Até") |
| Valor em R$ | `type="text" inputmode="decimal"` + máscara no JS; placeholder "0,00" |
| Upload | `.form-drop` (clique ou arraste) + `<input type="file" hidden>` + lista `.form-files` com remover (`.btn-icon--danger`) |

---

## 5. Comportamento (JS)

```javascript
/* MODAL — skill modal-formulario */
function _algumModalAberto(){ return !!document.querySelector('.overlay.open, .confirm-overlay.open'); }
function openModal(id){
  var ov = document.getElementById(id); if (!ov) return;
  ov.dataset.ger = (+ov.dataset.ger || 0) + 1; /* cada abertura tem um número (ver modalVivo) */
  ov.querySelectorAll('.btn.is-loading').forEach(function(b){ setBtnLoading(b, false); }); /* envio antigo não trava o reaberto */
  ov.querySelectorAll('.modal-error').forEach(function(e){ e.textContent = ''; e.classList.remove('show'); });
  ov.querySelectorAll('.form-group.is-invalid').forEach(function(g){ g.classList.remove('is-invalid'); });
  ov.classList.add('open');
  document.body.style.overflow = 'hidden';
}
/* Fecha pelo ✕ (e pelo código, depois de tirar o loading). Trava enquanto algum botão do modal carrega. */
function closeModal(id){
  var ov = document.getElementById(id); if (!ov) return;
  if (ov.querySelector('.btn.is-loading')) return; /* "Salvando…": o ✕ não fecha */
  ov.classList.remove('open');
  if (!_algumModalAberto()) document.body.style.overflow = '';
}
/* Esc NÃO fecha modal. NÃO existe listener de teclado para fechar nem de clique no overlay. */

/* Resposta atrasada: guarde o número da abertura antes de enviar e confira na volta. */
function modalGer(id){ var ov = document.getElementById(id); return ov ? (+ov.dataset.ger || 0) : 0; }
function modalVivo(id, ger){ var ov = document.getElementById(id); return !!ov && ov.classList.contains('open') && (+ov.dataset.ger || 0) === ger; }

/* Botão: assinatura única (btn = elemento ou id) */
function setBtnLoading(btn, on, label){
  if (typeof btn === 'string') btn = document.getElementById(btn);
  if (!btn) return;
  var lb = btn.querySelector('.btn-label');
  if (on && lb && !btn.dataset.rotulo) btn.dataset.rotulo = lb.textContent; /* guarda o texto original */
  btn.disabled = !!on; btn.classList.toggle('is-loading', !!on);
  if (lb) lb.textContent = label || (on ? lb.textContent : (btn.dataset.rotulo || lb.textContent));
  if (!on) delete btn.dataset.rotulo;
}
function showModalError(id, msg){ var el = document.getElementById(id); el.textContent = msg || ''; el.classList.toggle('show', !!msg); }
function marcarCampo(campoId, msg){
  var g = document.getElementById(campoId).closest('.form-group');
  g.classList.toggle('is-invalid', !!msg);
  var e = g.querySelector('.form-error'); if (e) e.textContent = msg || '';
}
function avisar(msg){ setTimeout(function(){ alert(msg); }, 50); } /* sucesso: depois de fechar o modal */

/* Confirmação no lugar de confirm(): um #ov-confirmar por página, reaproveitado */
var _confirmarAcao = null, _confirmarId = 0;
function confirmar(opt){ /* {titulo, texto (HTML já escapado), botao, gerundio, perigo, acao: function(){ return promise; }} */
  var ov = document.getElementById('ov-confirmar');
  ov.querySelector('.confirm-icon').style.display = opt.perigo ? '' : 'none';
  ov.querySelector('.confirm-title').textContent = opt.titulo;
  ov.querySelector('.confirm-desc').innerHTML = opt.texto;
  var b = ov.querySelector('.confirm-footer .btn');
  b.className = 'btn ' + (opt.perigo ? 'btn--danger' : 'btn--primary');
  b.dataset.label = opt.botao || 'Confirmar'; b.dataset.gerundio = opt.gerundio || 'Aguarde…';
  setBtnLoading(b, false, b.dataset.label);
  _confirmarAcao = opt.acao; _confirmarId++; /* cada confirmação aberta tem um número */
  ov.dataset.ger = (+ov.dataset.ger || 0) + 1;
  ov.classList.add('open'); document.body.style.overflow = 'hidden';
}
function _confirmarClique(b){
  if (!_confirmarAcao || b.disabled) return;
  var id = _confirmarId, acao = _confirmarAcao;
  setBtnLoading(b, true, b.dataset.gerundio);
  Promise.resolve().then(acao)
    .then(function(){
      if (id !== _confirmarId) return; /* outra confirmação foi aberta depois: não mexe nela */
      setBtnLoading(b, false, b.dataset.label); closeModal('ov-confirmar');
    })
    .catch(function(err){
      console.error(err);
      if (id === _confirmarId) { setBtnLoading(b, false, b.dataset.label); closeModal('ov-confirmar'); }
      avisar('Não foi possível concluir. ' + (err && err.message ? err.message : 'Tente de novo.'));
    });
}
```

Salvar (modelo):

```javascript
function salvarNovo(){
  var nome = document.getElementById('f-nome').value.trim();
  marcarCampo('f-nome', nome ? '' : 'Informe o nome.');
  if (!nome) return;
  showModalError('ov-novo-erro', '');
  var ger = modalGer('ov-novo'); /* número desta abertura */
  setBtnLoading('ov-novo-salvar', true, 'Salvando…'); /* a partir daqui o ✕ fica travado */
  supa.schema('dp_rh').rpc('x_salvar', { p_nome: nome })
    .then(function(r){
      if (r.error) throw r.error;
      recarregar();
      if (!modalVivo('ov-novo', ger)) { avisar('Solicitação salva.'); return; } /* modal já é outro: não mexe nele */
      setBtnLoading('ov-novo-salvar', false, 'Salvar'); /* tira o loading ANTES de fechar (senão o closeModal trava) */
      closeModal('ov-novo'); avisar('Solicitação salva.');
    })
    .catch(function(err){
      var msg = 'Não foi possível salvar. ' + (err && err.message ? err.message : 'Tente de novo.');
      if (!modalVivo('ov-novo', ger)) { avisar(msg); return; } /* erro de envio antigo: aviso na tela */
      setBtnLoading('ov-novo-salvar', false, 'Salvar');
      showModalError('ov-novo-erro', msg);
    });
}
```

Excluir (modelo):

```javascript
confirmar({ titulo: 'Excluir item?', perigo: true, botao: 'Excluir', gerundio: 'Excluindo…',
  texto: 'Você vai excluir <strong>' + esc(nome) + '</strong>. Esta ação não pode ser desfeita.',
  acao: function(){ return supa.schema('dp_rh').rpc('x_excluir', { p_id: id }).then(function(r){ if (r.error) throw r.error; recarregar(); }); } });
```

Regras do JS:
1. Sem `onclick` no overlay, sem `addEventListener('click')` no fundo, sem `if (e.target === overlay)`.
2. **Nenhum listener de Esc para modal.** Tire todo `keydown`/`Escape` que fecha modal (e mapas/funções que só existiam
   para ele). Esc pode continuar fechando o **drawer** (skill drawer-sobre) e setas podem navegar a foto.
3. Erro do servidor → `showModalError`; campo inválido → `marcarCampo`; sucesso → fechar + `avisar()`.
4. Texto que vem do banco entra com `textContent` ou escapado (`esc()`), nunca cru no `innerHTML`.
5. Abrir sempre com `openModal(id)` (limpa erro e validação). Para editar, preencha os campos **depois** do `openModal`.
6. A confirmação é reaproveitada: o `_confirmarId` garante que a resposta de uma ação antiga não feche nem destrave
   a confirmação nova.
7. **Trava do ✕ durante o envio:** todo envio liga o loading no botão (`setBtnLoading(btn, true, 'Salvando…')`) antes
   de chamar o servidor; o `closeModal` recusa fechar enquanto houver `.btn.is-loading` no modal. Por isso, no
   sucesso, **tire o loading antes de fechar**. Página com função de fechar própria (limpa estado ao fechar) faz a
   mesma checagem (ou chama `closeModal` primeiro e só limpa se ele fechou).
8. **Resposta atrasada:** antes de enviar, `var ger = modalGer(id)`; na volta, `if (!modalVivo(id, ger))` não toca
   no modal (nem fecha, nem tira loading, nem escreve erro no banner): no erro, `avisar(msg)`; no sucesso, só
   recarrega/avisa. O `openModal` zera o loading que tenha ficado preso no reaberto.

---

## 6. Mapa de migração (antigo → novo)

| Antigo | Novo |
|---|---|
| `.modal-overlay`, `.modal-bg`, `.sub-modal-bg`, `.info-ovl`, `.info-ov`, `.ginfo-overlay`, `.hm-overlay`, `.rl-overlay`, `#info-overlay` sem classe, overlays com prefixo (`adm-`, `benef-`, `mf-`, `ns-`, `epc-`, `ces-modal-`, `reg-modal-`, `rel-`, `cat-form`) | `.overlay` |
| `.active`, `.show`, `style.display='flex'`, `.modal-bg--hidden` | `.open` |
| `.modal-box`, `.modal-ed`, `.hm-card`, `.np-panel`, `.adm-modal`, `.mf-modal`… | `.modal` (+ `.modal--sm` / `.modal--wide`) |
| `.modal-handle` | remover |
| `.modal-head`, título `h3` 14px, `.candidate-name` | `.modal-header` + `.modal-title` |
| fechar em texto (`✕`, `×`), SVG 20px, `.btn-icon` como fechar | `.modal-close` (SVG 16 em 28×28) |
| `.modal-foot`, rodapé em linha à direita com fundo `#FAFAFA` | `.modal-footer` (coluna) / `.modal-footer-row` |
| `.btn-gerar`, `.spin` + `@keyframes rot`, `#btn-spin` com `style.display` | `.btn.btn--primary.btn--block` + `.btn-spin` + `.is-loading` (skill botoes) |
| botão "Cancelar" no rodapé | remover (fecha no ✕) |
| `.f-group/.f-label/.f-input/.f-select/.f-textarea`, `.modal-input/.modal-select/.modal-textarea`, `.modal-field-label`, `.ev-field`, `.field`, `.cert-field`, `.mf-*`, `.np-*`, `.hm-*` | `.form-group/.form-label/.form-input/.form-select/.form-textarea` |
| `.f-row.c2`, `.form-grid`, `.field-row`, `.dl-periodo-row` | `.form-row` (2 colunas) |
| `.form-row` usado como "um campo" (admissao, beneficios, sancoes) | `.form-group` |
| `.modal-section-title`, `.f-section`, `.form-divider` | `.form-section` |
| `.f-note` | `.form-hint` |
| `.f-checkbox`, `.ev-check`, `.modal-radio-label` | `.form-check` |
| `.ev-field-error` | `.form-group.is-invalid` + `.form-error` |
| `.cp-drop` | `.form-drop` + `.form-files` |
| `.sam-error`, `.adm-error`, `.benef-error`, `.epc-error`, `.ces-modal-error`, `.reg-err`, `.hm-err`, `.rl-error`, `.rel-error`, `.hol-erro`, `dg-erro`/`dl-erro`, erro inline com `style`, `alert('Erro…')` | `.modal-error` (`showModalError`) |
| `confirm(...)`, `prompt(...)`, `.del-modal` | modal de confirmação (`confirmar({...})`) / formulário `.modal--sm` |
| toast (`.toast`, `showToast`), tela de sucesso dentro do modal | fechar + `avisar()` |
| 5 assinaturas de `setBtnLoading` | `setBtnLoading(btn, on, label)` |
| z-index 100/200/400/450/500/9000/99999 em modal | 300 (modal) · 400 (confirmação) |

**Não migrar aqui:** `.drawer-*` (drawer-sobre), `.chart-info-btn` (dashboards), `.loading-overlay` (carregamento).

---

## 7. Roteiro para padronizar uma página

1. Sincronize com o `main`; confira se outro agente mexeu no arquivo há pouco.
2. Liste os modais da página (overlays, `confirm()`, `prompt()`, toasts).
3. Troque CSS e classes pelo shell e campos desta skill (mapa da seção 6); apague o CSS antigo que ficar sem uso.
4. Cole o JS da seção 5 e troque as funções antigas de abrir/fechar e loading; **apague** os listeners de Esc que fecham modal.
5. Troque cada `confirm()`/`prompt()` por `confirmar()` / formulário pequeno; acrescente **um** `#ov-confirmar` na página.
6. Mantenha os `data-aba-id`/`data-botao-id` e os `onclick` de negócio exatamente como estavam.
7. Valide: `node git-claude/testes/jscheck.js <arquivo>` e `node git-claude/testes/oncheck.js <arquivo>`; abra no
   app: abre, fecha no ✕, **não** fecha no Esc nem clicando fora, o ✕ não fecha durante "Salvando…", erro aparece no
   banner, sucesso fecha e avisa, resposta atrasada não mexe no modal reaberto.
8. Um PR por página (ou grupo pequeno); merge só com "merge" explícito do dono.

## Checklist
- [ ] `.overlay` + `.open`, z-index 300 (confirmação 400); centralizado; `padding:20px`; sem handle.
- [ ] `.modal` raio 14px, `overflow:hidden`, só o `.modal-body` rola; larguras 580 / 460 / 360 / 860.
- [ ] Header com título (eyebrow opcional) e ✕ SVG 16 em 28×28 com `aria-label`; `role="dialog" aria-modal aria-labelledby`.
- [ ] Fecha só no ✕ (Esc não fecha, clique fora não fecha); ✕ travado durante o envio; scroll do fundo travado e destravado no fim.
- [ ] Envio guarda `modalGer` e confere `modalVivo` na volta; erro de resposta atrasada vira `avisar()`.
- [ ] Campos `.form-*` (rótulo DM Mono 9px; controle DM Sans 13px raio 6px; `.form-row` 2 colunas; obrigatório `*`; erro no campo).
- [ ] Botões do sistema `.btn` (skill botoes); sem "Cancelar"; loading `.btn-spin` + gerúndio; erro em `.modal-error`.
- [ ] Sucesso fecha o modal e avisa com `alert()`; sem toast; sem `confirm()`/`prompt()`.
- [ ] Nenhum carregamento de página (`.loading-overlay`) disparado por ação do modal.
- [ ] JS validado (sem erro de sintaxe).
