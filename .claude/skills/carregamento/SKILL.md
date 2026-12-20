---
name: carregamento
description: >-
  Carregamento de PÁGINA do Portal Líderes (repo lideres, compliance/**): o overlay
  padrão .loading-overlay (tela inteira, fundo branco 75%, spinner 28px carbon,
  texto "Carregando dados..." em DM Mono 11px, z-index 500). Define o CSS, o HTML
  (um por página, já com .show, irmão do footer e FORA do #zoom-content), o JS
  (showLoading/hideLoading com contador para cargas em paralelo, comLoading(promise)
  que sempre esconde no sucesso e no erro, e trava de segurança de 20 s), quando usar
  (carga inicial e carga de aba) e quando NÃO usar (salvar/excluir/gerar usam o
  spinner do botão, skill botoes), o que fica proibido (placeholders "Carregando…"
  em containers, loaders próprios, CSS duplicado) e a versão React (escalas/src/App.jsx).
  Página-modelo: git-claude/catalogo-carregamento.html. Use SEMPRE que for criar
  página nova que busca dados, mexer em loadData/carregarDados/qualquer fetch ou rpc
  do Supabase, em showLoading/hideLoading, no #loading-overlay ou no spinner de
  página; e quando o pedido falar em "carregamento", "carregando", "loading",
  "spinner", "tela de carregamento", "Carregando dados", "travou carregando" ou
  "não some o carregando". NÃO cobre: o spinner do botão (.btn-spin, skill botoes),
  o ícone girando do Atualizar (hr-spin, skill header-abas-footer) nem o
  "Verificando acesso…" do gate (skill controle-de-login-e-logs).
---

# Carregamento de página — Portal Líderes

Toda página que busca dados mostra **um único overlay** enquanto carrega: tela inteira em branco translúcido,
spinner girando e o texto **"Carregando dados..."**. **Catálogo visual (página de teste):
`git-claude/catalogo-carregamento.html`** — abra para ver o overlay, a carga em paralelo, o erro e a aba lazy
funcionando.

> Esta skill substitui o `git-claude/readmeload.md` e o `git-claude/CLAUDE.md §6`. Quando houver conflito, vale
> esta skill. (A antiga página-modelo `kpis/manutencao/index.html` **não** segue o padrão: não use como modelo.)

## Relação com as outras skills
- **`botoes`** — loading de **ação** (salvar, excluir, gerar, enviar) é o `.btn-spin` **no botão** + texto em
  gerúndio. O overlay desta skill é só para **carregar dados da página/aba**.
- **`header-abas-footer`** — o "Atualizar" (`hardRefresh`) gira o próprio ícone (`hr-spin`); depois que a página
  recarrega, quem aparece é este overlay. O overlay fica **fora** do `#zoom-content` que essa skill define.
- **`controle-de-login-e-logs`** — enquanto o gate verifica o acesso (`html[data-auth=pending]`), tudo fica
  escondido e só aparece o "Verificando acesso…" do gate. O overlay desta página aparece **depois**, quando o gate
  libera. São dois momentos, não dois spinners juntos. Não mexa no gate.
- **`modal-formulario`** — dentro de modal, o loading é o do botão (`.btn-spin`), **nunca** este overlay.

---

## 1. CSS (copiar e colar, uma vez por página)

```css
/* LOADING OVERLAY — skill carregamento */
.loading-overlay { display: none; position: fixed; inset: 0; background: rgba(255,255,255,.75); z-index: 500; align-items: center; justify-content: center; flex-direction: column; gap: 10px; }
.loading-overlay.show { display: flex; }
.loading-overlay .spinner { width: 28px; height: 28px; border: 3px solid var(--border, #E2E2E2); border-top-color: var(--carbon, #35383F); border-radius: 50%; animation: spin .7s linear infinite; }
.loading-overlay span { font-family: 'DM Mono', monospace; font-size: 11px; color: var(--mid, #555); }
@keyframes spin { to { transform: rotate(360deg); } }
```

| Item | Valor |
|---|---|
| Fundo | `rgba(255,255,255,.75)`, tela inteira (`position:fixed; inset:0`) |
| z-index | **500** — acima do header (100), drawer (300/301) e modais (300/400) |
| Spinner | **28×28**, borda **3px** `--border`, giro `--carbon`, `.7s linear` |
| Texto | **"Carregando dados..."**, DM Mono **11px**, `--mid` (#555) |
| Espaço | `gap:10px` entre spinner e texto |

- Use **`--mid`** no texto (com fallback `#555`). Páginas que só têm `--t2` funcionam pelo fallback; não troque
  para `--t2` e não use `--t1` no spinner (o `ces.html` faz isso — corrigir).
- O seletor do spinner é **escopado** (`.loading-overlay .spinner`), para não pegar outros `.spinner` da página.
- `@keyframes spin` **uma vez** por página. Não renomeie (outras partes da página podem usar `spin`).

## 2. HTML (um por página)

```html
<!-- LOADING OVERLAY — skill carregamento -->
<div class="loading-overlay show" id="loading-overlay" role="status" aria-live="polite">
  <div class="spinner"></div>
  <span>Carregando dados...</span>
</div>
```

**Onde fica:** **imediatamente antes do `<footer class="footer">`**, como filho direto do `<body>`:
- **fora do `#zoom-content`** — o zoom do header (0,7×–1,6×) não pode escalar o overlay;
- fora de qualquer aba/view (`#view-*`, `#tab-*`) e fora do drawer — se a view esconder, o overlay não pode sumir junto;
- **nunca** depois do footer ou dos `<script>`.

**Já nasce com `.show`**: a pessoa vê o carregando desde o primeiro instante, antes do JS rodar. Quem tira é o JS
(seção 3). Só **um** `id="loading-overlay"` por página.

> Página com estrutura quebrada (ex.: `kpis/rh/bancodehoras.html`, com o `<footer>` antes do header): coloque o
> overlay como último filho do `<body>` antes dos `<script>`, e avise o dono da estrutura.

## 3. JS (copiar e colar, junto das funções utilitárias)

```javascript
/* LOADING — skill carregamento: contador (cargas em paralelo) + geração + trava de segurança de 20 s */
var _loadN = 0, _loadGen = 0, _loadWatch = null;
function _loadEl(){ return document.getElementById('loading-overlay'); }
function _loadArm(){
  clearTimeout(_loadWatch);
  _loadWatch = setTimeout(function(){
    _loadGen++; _loadN = 0; var el = _loadEl(); if (el) el.classList.remove('show'); /* cargas antigas não descontam mais */
    console.warn('[carregamento] passou de 20 s: overlay escondido pela trava de segurança');
  }, 20000);
}
function showLoading(){ _loadN++; var el = _loadEl(); if (el) el.classList.add('show'); _loadArm(); return _loadGen; }
function hideLoading(gen){
  if (gen !== undefined && gen !== _loadGen) return; /* carga de antes da trava de 20 s: ignora */
  _loadN = Math.max(0, _loadN - 1);
  if (_loadN === 0) { var el = _loadEl(); if (el) el.classList.remove('show'); clearTimeout(_loadWatch); }
}
/* Envolve qualquer promise (fetch, rpc do Supabase, Promise.all): mostra e SEMPRE esconde, no sucesso e no erro. */
function comLoading(p){ var g = showLoading(); return Promise.resolve(p).finally(function(){ hideLoading(g); }); }
_loadArm(); /* cobre o .show inicial do HTML caso a página nunca chame hideLoading */
```

Como usar:

```javascript
/* carga inicial — um rpc */
function carregarDados(){
  return comLoading(supa.schema('dp_rh').rpc('x_listar'))
    .then(function(r){ if (r.error) throw r.error; render(r.data || []); })
    .catch(function(err){ console.error('x_listar', err); mostrarErroPagina('Não foi possível carregar os dados.'); });
}

/* carga inicial — vários em paralelo: UM comLoading em volta do Promise.all */
comLoading(Promise.all([ rpcA(), rpcB(), rpcC() ]))
  .then(function(rs){ /* render */ })
  .catch(tratarErro);

/* aba carregada sob demanda (lazy) — mostra o overlay só na 1ª vez */
function abrirAbaHistorico(){
  setTab('historico');
  if (_histCarregado) return;
  comLoading(rpcHistorico()).then(function(r){ _histCarregado = true; renderHistorico(r.data); }).catch(tratarErro);
}
```

**Regras do JS:**
1. **Toda** carga de dados passa por `comLoading(...)`. Se precisar fazer à mão, guarde o retorno do `showLoading()`
   e devolva no fim: `var g = showLoading(); … .finally(function(){ hideLoading(g); })`. Nunca esconda só no
   `.then` de sucesso: erro de rede deixa a tela travada.
2. Cargas em paralelo: um `comLoading` em volta do `Promise.all`, **ou** um `comLoading` em cada (o contador só
   esconde quando a última terminar). Nunca um `hideLoading()` solto no meio.
3. Não esconda **antes** de terminar o que a tela precisa (ex.: esconder no fim das "Ferramentas" do drawer
   enquanto a lista principal ainda carrega).
4. Sem `if (aba === 'sobre') return;` dentro do `showLoading`: quem decide é quem chama.
5. A trava de 20 s é o último recurso. Se ela disparar, o bug é da página (faltou `.finally`): corrija. Quando ela
   dispara, as cargas que ainda estavam pendentes ficam "velhas" (`_loadGen` muda): se voltarem depois, não
   escondem o carregando de uma carga nova. `hideLoading()` sem argumento só serve para tirar o `.show` inicial.
6. Funções e nomes fixos: `showLoading`, `hideLoading`, `comLoading`. Sem `setLoading(bool)`, sem
   `showLoading(true/false)`, sem `classList` direto espalhado pela página.

## 4. Quando usar e quando não usar

| Situação | O que usar |
|---|---|
| Carga inicial da página | **Overlay** (nasce com `.show`; `comLoading` na carga) |
| Trocar filtro que busca de novo no servidor | **Overlay** (`comLoading`) |
| Aba que carrega sob demanda (1ª vez) | **Overlay** (`comLoading`) |
| Salvar, excluir, gerar documento, enviar | **Botão**: `.btn-spin` + gerúndio (skill `botoes`). Nada de overlay |
| Ação dentro de modal | **Botão** do modal (skill `modal-formulario`). Nada de overlay |
| Filtro que só refaz o desenho com dados já carregados | Nada (é instantâneo) |
| Atualizar (header) | Ícone `hr-spin` + recarrega; depois o overlay da carga inicial |

## 5. Proibido (remover ao padronizar a página)

- Placeholders de carregamento dentro de containers: `<div>Carregando…</div>`, `"Carregando…"` em `tbody`, em
  `.chart-vazio`, `.dev-empty`, `#ft-accordion-*`, `placeholder="Carregando..."` em input, IIFE que injeta
  "Carregando…" em seção. O overlay cobre a carga; depois dela a seção mostra os dados **ou** o estado vazio
  ("Nenhum registro…").
- Loaders próprios: `.tools-loading`, `.flux-loading`, `.proc-loading`, `#cl-loading`, spinners caseiros inline
  (24px dentro de aba), `.loading-state`, `#loading-screen`.
- Overlay **inerte** (existe mas nunca aparece) ou **órfão** (CSS sem elemento).
- Cópias do CSS escopadas em `#view-sobre` / `#tab-sobre` (sobra dos merges de governança: não pegam em nada) e
  `@keyframes spin` repetido.
- Overlay usado para "Salvando…", "Criando…", "Importando…": isso é do botão.

**Pode ficar:** o estado vazio depois da carga; o texto "—" ou "Atualizando…" no **footer** (data de atualização,
skill `header-abas-footer`); o select de opções desabilitado até as opções chegarem.

## 6. React (`escalas/src/App.jsx`)

Mesmo visual e regras. O elemento fica no JSX antes do footer, com a classe ligada a um contador de cargas:

```jsx
const [carregando, setCarregando] = useState(1); // 1 = já nasce mostrando (a carga inicial)
const fim = () => setCarregando(n => Math.max(0, n - 1));
const comLoading = (p) => { setCarregando(n => n + 1); return Promise.resolve(p).finally(fim); }; // cargas seguintes
useEffect(() => { Promise.resolve(carregarTudo()).finally(fim); }, []); // a inicial só desconta o 1
// ...
<div className={'loading-overlay' + (carregando > 0 ? ' show' : '')} id="loading-overlay" role="status" aria-live="polite">
  <div className="spinner" /><span>Carregando dados...</span>
</div>
```

Ao trocar de semana/filtro, descarte a resposta antiga (guarde a chave da busca e ignore o retorno se ela mudou).

## 7. Como padronizar uma página (roteiro do agente que aplica)

1. Sincronize com o `main` e confira se outro agente mexeu no arquivo há pouco.
2. Remova CSS duplicado/morto do overlay; deixe **um** bloco da seção 1.
3. Garanta **um** elemento da seção 2, com `.show`, antes do `<footer>`, fora do `#zoom-content`.
4. Cole o JS da seção 3 (remova versões antigas de `showLoading`/`hideLoading`/`setLoading`).
5. Envolva cada carga em `comLoading(...)`; tire os `hideLoading()` soltos e os `classList` diretos.
6. Remova os placeholders e loaders proibidos (seção 5), trocando por estado vazio depois da carga.
7. Troque o comentário antigo `/* LOADING OVERLAY — padrão único do portal (git-claude/readmeload.md) */` por
   `/* LOADING OVERLAY — skill carregamento */`.
8. Valide: `node git-claude/testes/jscheck.js <arquivo>` e `node git-claude/testes/oncheck.js <arquivo>`; abra no
   app e confira: aparece ao abrir, some ao terminar, some quando a rede falha, não fica atrás de nada, não escala
   com o zoom.
9. Um PR por página (ou grupo pequeno); merge só com "merge" explícito do dono.

## Checklist
- [ ] Um único `#loading-overlay`, já com `.show`, antes do `<footer>`, fora do `#zoom-content`, das views e do drawer.
- [ ] CSS da seção 1, uma vez: fundo 75%, z-index 500, spinner 28px/3px carbon, texto "Carregando dados..." DM Mono 11px `--mid`.
- [ ] JS da seção 3: `showLoading`/`hideLoading` com contador e geração, `comLoading`, trava de 20 s.
- [ ] Toda carga passa por `comLoading` (ou `var g = showLoading()` + `.finally(function(){ hideLoading(g); })`); some no sucesso **e** no erro.
- [ ] Cargas em paralelo não escondem antes da última terminar.
- [ ] Aba lazy usa o overlay na 1ª carga.
- [ ] Ações (salvar/excluir/gerar) usam o botão, não o overlay.
- [ ] Sem placeholders "Carregando…" em containers, sem loaders próprios, sem CSS duplicado ou órfão.
- [ ] JS validado (sem erro de sintaxe).
