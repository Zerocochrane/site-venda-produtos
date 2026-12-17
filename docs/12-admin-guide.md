# 12. Guia do painel administrativo (para a equipe)

> Este guia é para funcionários e administradores da loja, por isso está em português. Endereço do painel: **https://www.prohospital.com.br/admin**

## 12.1 Perfis de acesso

| O que você pode fazer | Funcionário | Administrador |
|---|:-:|:-:|
| Ver a visão geral do dia | ✅ | ✅ |
| Cadastrar e publicar produtos | ✅ | ✅ |
| Escrever notícias | ✅ | ✅ |
| Criar promoções | ✅ | ✅ |
| Controlar o estoque | ✅ | ✅ |
| Atender pedidos, locações e mensagens | ✅ | ✅ |
| Aprovar contas PJ | ✅ | ✅ |
| Ver o **relatório financeiro** | ❌ | ✅ |
| Cadastrar funcionários, banners, páginas, cupons e configurações | ❌ | ✅ |

Tudo o que é feito no painel fica registrado (quem fez, o quê e quando).

## 12.2 Primeiro acesso

1. Você recebe um e-mail de convite. Clique no link (vale 48 horas) e crie sua senha.
2. Entre em **/admin/entrar** com seu e-mail e senha.
3. Esqueceu a senha? Use "Esqueci minha senha" na tela de entrada.

## 12.3 Cadastrar um produto

Menu **Produtos → Novo produto**.

**Todos os campos são obrigatórios para publicar:**

| Seção | Campos |
|---|---|
| Informações | Nome, categoria, marca, modelo, itens inclusos, garantia |
| Fotos | Pelo menos 1 foto (arraste para mudar a ordem; a primeira é a capa) |
| Preços | **Preço PF** (pessoa física) e **Preço PJ** (empresas) |
| Descrição | Texto com pelo menos 50 caracteres |
| Ficha técnica | Pelo menos 1 linha (ex.: "Material: Silicone") |
| Estoque | Código (SKU), código de barras, **estoque inicial** e **aviso de estoque baixo** ("Avisar quando restarem X unidades ou menos") |
| Envio | Peso (g) e medidas da embalagem (cm) |
| Locação | Se for produto de locação, o período (ex.: 30 dias) |

- **Salvar rascunho:** guarda o que já foi preenchido. Rascunhos não aparecem na loja.
- **Publicar:** só fica disponível quando tudo estiver preenchido. Os campos que faltam ficam marcados em vermelho e a barra de progresso mostra o que falta.
- **Variações** (ex.: tamanhos): em "Variações", informe o nome da opção (ex.: "Tamanho") e cadastre cada variação com seu código, preços PF/PJ e estoque.
- Se o preço PJ for maior que o PF, o sistema avisa, mas deixa salvar.

## 12.4 Criar uma promoção

Menu **Promoções → Nova promoção**.

1. **Nome** (interno) e **selo** que aparece na loja (ex.: "BLACK FRIDAY").
2. **Desconto:** em % (até 90%) ou em R$.
3. **Aplicar em:**
   - **Produtos específicos:** busque e selecione os produtos (ou só algumas variações); ou
   - **Tipo de produto:** escolha uma ou mais categorias. Marque "incluir subcategorias" para valer também nas categorias de dentro. Produtos cadastrados depois na categoria entram automaticamente.
4. **Para quem:** PF, PJ ou ambos.
5. **Início e fim** (data e hora).
6. Confira a **pré-visualização**: cada produto com o preço antes → depois. Produtos que já estão em outra promoção aparecem destacados (o cliente sempre paga o menor preço; os descontos não se somam).
7. Salve. A promoção começa e termina sozinha. Você pode **pausar**, **retomar** ou **encerrar agora** a qualquer momento.

Atalhos: na lista de produtos, selecione produtos → "Criar promoção"; na categoria → "Criar promoção para esta categoria".

## 12.5 Controle de estoque

Menu **Estoque**.

| Cor | Situação | Significado |
|---|---|---|
| 🟢 Verde | OK | Acima do aviso de estoque baixo |
| 🟡 Amarelo | Baixo | Igual ou abaixo do aviso |
| 🔴 Vermelho | Esgotado | Zero unidades. Na loja aparece "Avise-me quando chegar" |

- Os itens baixos e esgotados aparecem primeiro. Use os cartões do topo para filtrar.
- **Entrada:** chegou mercadoria → informe a quantidade e uma observação (ex.: número da nota).
- **Ajuste:** depois de uma contagem, informe a quantidade correta e o motivo.
- **Perda / avaria** e **devolução:** informe a quantidade e o motivo.
- **Histórico:** mostra todas as movimentações do item (vendas, cancelamentos, entradas, ajustes), com data e responsável.
- O aviso de estoque baixo pode ser alterado direto na tabela.
- As vendas baixam o estoque sozinhas, e cancelamentos devolvem. Não é preciso lançar vendas manualmente.
- Quando um item fica baixo ou esgota, aparece uma notificação no sino do painel.

## 12.6 Pedidos

Menu **Pedidos**.

| Situação | O que fazer |
|---|---|
| Aguardando pagamento | Nada: o Pix expira sozinho e o pedido é cancelado |
| Pago | Separar os produtos e emitir a nota → mudar para **Faturado** |
| Faturado | Postar e informar o **código de rastreio** → **Enviado** (o cliente recebe e-mail) |
| Enviado | Quando entregue → **Entregue** |

Cancelar um pedido pago devolve o estoque e o administrador faz o estorno do pagamento.

## 12.7 Clientes e contas PJ

Menu **Clientes → Aguardando aprovação**. Confira o CNPJ e a inscrição estadual e clique em **Aprovar** (o cliente passa a ver os preços PJ) ou **Recusar** (informe o motivo; o cliente recebe e-mail).

## 12.8 Notícias

Menu **Notícias → Nova notícia**: título, foto de capa, resumo e texto. Publique na hora ou agende data e hora.

## 12.9 Relatório financeiro (somente administrador)

Menu **Financeiro**.

- Escolha o período (este mês, 3/6/12 meses, este ano ou personalizado), a categoria e PF/PJ.
- **Cartões:** faturamento, pedidos, produtos vendidos, ticket médio, novos clientes e estornos, com a variação em relação ao período anterior.
- **Gráfico mês a mês:** faturamento, pedidos ou unidades, com PF e PJ separados e o mesmo período do ano anterior.
- **Mais vendidos:** por unidades ou por faturamento.
- **Perfil dos clientes:** PF × PJ, faixa de idade, gênero, estados e cidades, formas de pagamento. Grupos com menos de 5 clientes aparecem como "outros" (proteção de dados).
- **Promoções:** quanto cada promoção vendeu e quanto deu de desconto.
- **Exportar:** Excel ou CSV.

Só pedidos pagos entram no relatório, pela data do pagamento.

## 12.10 Dúvidas e problemas

Suporte: Paulo Neto, WhatsApp (32) 93500-9097, prfneto@gamail.com. Informe o que estava fazendo, o número do pedido ou o nome do produto e, se possível, envie um print da tela.
