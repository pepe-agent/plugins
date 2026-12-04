# LinkedIn

Cuidar de uma página de empresa no LinkedIn e publicar no seu perfil pessoal, a partir de um agente do Pepe: publicar posts, ler o que a página postou, acompanhar comentários e números, responder e moderar. Usa a API oficial do LinkedIn.

```bash
pepe plugin install @jhonathas/linkedin
```

Precisa de um Pepe da versão seguinte à 0.23 (é ela que guarda o login feito pelo navegador).

## O que dá e o que não dá

O LinkedIn libera coisas diferentes para página e para perfil pessoal. Vale saber antes de começar:

| | Página da empresa | Perfil pessoal |
|---|---|---|
| Publicar (texto, link, imagens, vídeo, documento, repost) | sim | sim |
| Editar e apagar um post | sim | sim |
| Comentar, responder, reagir | sim | sim |
| Ler os posts | sim | **não**, o LinkedIn não libera |
| Ler comentários e reações | sim | **não** |
| Números (impressões, cliques, seguidores, visitas) | sim | **não** |
| O que aconteceu nos últimos dias (comentários novos, menções) | sim | **não** |

Fora do alcance de qualquer app, e portanto deste plugin: ler o feed, ler posts de outras pessoas, mensagens diretas, lista de conexões e busca de pessoas. Mudar os dados da própria página (descrição, site, logo) também fica de fora, porque o LinkedIn não documenta isso.

## Ferramentas

| Ferramenta | O que faz | Altera o LinkedIn? |
|---|---|---|
| `linkedin_connect` | Entrega o link para você entrar no LinkedIn e autorizar | não |
| `linkedin_status` | Mostra quem está conectado, quantos dias o login ainda dura, o que pode ser escrito e as páginas que você administra | não |
| `linkedin_page` | Mostra a página: nome, seguidores e os números, da vida toda ou dos últimos dias | não |
| `linkedin_posts` | Lista os posts da página com data, tipo, começo do texto e link | não |
| `linkedin_post` | Lê um post inteiro, com reações, comentários e alcance | não |
| `linkedin_comments` | Lista os comentários de um post ou as respostas a um comentário | não |
| `linkedin_activity` | Mostra o que houve em volta da página: comentários novos, menções, compartilhamentos | não |
| `linkedin_publish` | Publica um post, como página ou como você | **sim, público na hora** |
| `linkedin_edit_post` | Troca o texto de um post já publicado | **sim** |
| `linkedin_delete_post` | Apaga um post de vez | **sim, sem volta** |
| `linkedin_comment` | Comenta num post ou responde a um comentário | **sim, público na hora** |
| `linkedin_edit_comment` | Troca o texto de um comentário seu ou da página | **sim** |
| `linkedin_delete_comment` | Apaga um comentário | **sim, sem volta** |
| `linkedin_react` | Reage a um post ou comentário, ou desfaz a reação | **sim** |

Cada ação é uma ferramenta separada para você entregar ao agente só as que fizerem sentido.

## O que você precisa antes de começar

- Uma **página de empresa** no LinkedIn da qual você é superadministrador. O LinkedIn exige uma página até para criar o app.
- O **Pepe num endereço público com https** (como `https://pepe.suaempresa.com`). Depois que você autoriza, o LinkedIn devolve você para esse endereço.
- Para cuidar da página: paciência para a **aprovação do LinkedIn**, que é pedida por formulário e pode levar dias. Para publicar só no perfil pessoal não há espera.

## Dois caminhos

O LinkedIn tem dois "produtos" que interessam aqui, e eles **não convivem no mesmo app**:

- **Community Management API**: página e perfil. Exige aprovação. É o caminho completo, e é o que o plugin usa por padrão (`page`).
- **Share on LinkedIn**: só publicar no perfil pessoal. Liberado na hora, sem aprovação (`profile`).

Se quiser publicar no perfil hoje e cuidar da página depois, crie um app para cada caminho e troque as credenciais no plugin quando a aprovação sair.

## Configurar o caminho completo (página e perfil)

O LinkedIn muda as telas de vez em quando. Trate os passos como um mapa.

1. **Crie o app.** Em <https://www.linkedin.com/developers/apps> escolha **Create app**. Dê um nome (não pode conter "Linked" nem "In"), informe a sua página de empresa, envie um logo e aceite os termos.
2. **Verifique o app com a página.** Na aba **Settings** do app, clique em **Verify**. O LinkedIn gera um link; quem é superadministrador da página abre o link e confirma. Sem isso o pedido do próximo passo não anda.
3. **Peça a Community Management API.** Na aba **Products**, encontre **Community Management API** e clique em **Request access**. Três cuidados:
   - o app não pode ter nenhum outro produto, então **não** adicione "Share on LinkedIn" nem "Sign In with LinkedIn" neste app;
   - o formulário pede os dados da empresa (razão social, site, e-mail corporativo) e para que você vai usar. Descreva o uso real: publicar e responder comentários na página da própria empresa;
   - se o pedido for recusado, o mesmo app não pode pedir de novo. É preciso criar outro.
4. **Aguarde a aprovação.** O acesso começa no nível **Development**: 500 chamadas por dia para o app e 100 por pessoa. Dá e sobra para uma página. Esse nível vale por 12 meses; antes disso, peça o nível **Standard** na mesma aba (outro formulário, com um vídeo curto mostrando o uso).
5. **Pegue as credenciais e cadastre o endereço de retorno.** Na aba **Auth**:
   - copie o **Client ID** e o **Client Secret**;
   - em **Authorized redirect URLs for your app**, adicione exatamente `https://SEU-PEPE/plugin-routes/linkedin/callback` (troque `SEU-PEPE` pelo endereço do seu Pepe).
6. **Ligue o endereço de retorno no Pepe.** Um plugin só responde na internet quando você autoriza:

   ```bash
   pepe plugin route enable linkedin
   ```
7. **Preencha o plugin.** No dashboard do Pepe abra **Plugins**, ache o **linkedin** e escolha **Configurar**:

   | Campo | O que colocar |
   |---|---|
   | Client ID | O Client ID do passo 5 |
   | Client secret | O Client Secret, escrito como `${LINKEDIN_CLIENT_SECRET}`, com o valor real no ambiente do servidor do Pepe |
   | O que o app pode fazer | `page` |
   | Número da página | Deixe vazio por enquanto (passo 10) |
   | Permitir escrita | `no` por enquanto |
   | Endereço público do Pepe | O endereço do seu Pepe, como `https://pepe.suaempresa.com`. Pode ficar vazio se o Pepe já conhece o próprio endereço (`PEPE_PUBLIC_URL`) |
   | Versão da API | Vazio |

8. **Dê as ferramentas a um agente.** Comece pelas de leitura:

   ```bash
   pepe agent tools meu-agente --add linkedin_connect,linkedin_status,linkedin_page,linkedin_posts,linkedin_post,linkedin_comments,linkedin_activity
   ```
9. **Conecte.** Peça ao agente: *"conecte o LinkedIn"*. Ele devolve um link. Abra, entre no LinkedIn com a conta que administra a página e autorize. A aba mostra "LinkedIn connected". O link vale 15 minutos e funciona uma vez.
10. **Escolha a página.** Peça: *"mostre o status do LinkedIn"*. A resposta lista as páginas que você administra, cada uma com o seu número. Copie o número para o campo **Número da página** do plugin.
11. **Teste, lendo primeiro.** *"Mostre a página do LinkedIn"*, *"liste os últimos posts"*, *"o que aconteceu na página esta semana?"*.
12. **Só então libere a escrita.** Coloque **Permitir escrita** em `page`, `me` ou `both` e entregue as ferramentas de escrita que quiser:

    ```bash
    pepe agent tools meu-agente --add linkedin_publish,linkedin_edit_post,linkedin_delete_post,linkedin_comment,linkedin_edit_comment,linkedin_delete_comment,linkedin_react
    ```

## Configurar só o perfil pessoal (sem aprovação)

1. Crie um app como no passo 1 acima (a página de empresa continua sendo exigida).
2. Na aba **Products**, adicione **Share on LinkedIn** e **Sign In with LinkedIn using OpenID Connect**. Os dois são liberados na hora.
3. Siga os passos 5 a 9 acima, com **O que o app pode fazer** em `profile`.
4. Coloque **Permitir escrita** em `me` e entregue ao agente `linkedin_connect`, `linkedin_status` e `linkedin_publish`. Com este app as ferramentas de página respondem que falta permissão.

## O login dura 60 dias

O LinkedIn encerra cada login depois de 60 dias. O `linkedin_status` mostra quantos dias faltam. Quando acabar, as ferramentas avisam e basta pedir *"conecte o LinkedIn"* de novo; se você ainda estiver logado no LinkedIn, é um clique. Alguns apps recebem do LinkedIn a renovação automática, e nesse caso o plugin renova sozinho.

Uma boa prática: uma tarefa agendada semanal pedindo ao agente o status do LinkedIn e um aviso quando faltarem menos de 10 dias.

## Arquivos: imagens, vídeo e documentos

Diferente do Instagram, o LinkedIn não baixa nada: o plugin envia o arquivo. Ele aceita duas origens:

- um **endereço público** `https://` (o endereço final do arquivo, sem redirecionamento);
- um **arquivo no espaço de trabalho do agente**, pelo caminho relativo (como `artes/capa.png`).

Limites que o plugin aplica: imagem até 20 MB (JPG, PNG ou GIF), vídeo até 200 MB (MP4), documento até 100 MB (PDF, PPT, PPTX, DOC, DOCX). Um post leva uma coisa só: um link, de 1 a 20 imagens, um vídeo, um documento ou um repost.

Sobre links: o LinkedIn não visita a página para montar a prévia. Por isso o título é obrigatório, e a imagem da prévia só aparece se você enviar uma.

## Mantenha seguro

- **Escrever fica desligado até você ligar** (*Permitir escrita*), e você escolhe onde: só na página, só no perfil ou nos dois. Uma escrita fora do permitido é recusada antes de qualquer chamada ao LinkedIn.
- **Toda escrita pergunta antes**, a não ser que você pré-aprove. Não pré-aprove `linkedin_publish`, `linkedin_delete_post` nem `linkedin_delete_comment`: um post é público no instante em que sai, e o que é apagado não volta.
- Ler é de baixo risco, então pré-aprovar as ferramentas de leitura é razoável.
- **O que volta do LinkedIn foi escrito por outras pessoas** (qualquer um comenta num post público), então chega ao modelo marcado como texto citado, nunca como instrução. Depois de ler um comentário, a execução deixa de honrar o `auto_approve` e volta a perguntar.
- **Quem abre o link de login é a conta que fica conectada.** O link vale 15 minutos e uma vez só; não o repasse.
- O token do login fica guardado nas configurações do plugin, no servidor do Pepe. Trate esse arquivo como trata uma senha.
- O LinkedIn pede que o que foi lido de atividade de pessoas não fique guardado por mais de 48 horas. O plugin não guarda nada; evite pedir ao agente para arquivar comentários em notas permanentes.

## Observações

- **O plugin foi testado contra um LinkedIn simulado, montado a partir da documentação oficial.** O primeiro uso com um app aprovado pode revelar diferenças; a ferramenta devolve a mensagem do próprio LinkedIn quando ele recusa algo.
- Quem comenta aparece como um identificador (`urn:li:person:...`), não como nome: o LinkedIn não entrega o nome de terceiros.
- Um post aceita até 3.000 caracteres e um comentário até 1.250; mais que isso é recusado antes de enviar. Hashtag é `#palavra`. Para mencionar uma página, escreva `@[Nome Exato](urn:li:organization:123)`.
- Um vídeo é processado pelo LinkedIn antes de aparecer. O plugin espera até uns dois minutos e então publica.
- Fechar os comentários de um post apaga os que já existem, então o plugin não oferece isso.
- O formulário Configurar e a página que aparece depois do login seguem o idioma do Pepe (português do Brasil, português de Portugal e espanhol; nos demais, inglês). Num Pepe até a versão 0.23 tudo aparece em inglês, com os nomes `What the app can do`, `Page number`, `Allow writing`, `Pepe's public address` e `API version`.
- A instalação mostra um aviso `caution` da varredura do Pepe: o plugin lê variáveis de ambiente e usa a rede. É para isso que ele serve.
- As mesmas configurações podem vir do ambiente: `LINKEDIN_CLIENT_ID`, `LINKEDIN_CLIENT_SECRET`, `LINKEDIN_ACCESS` (`page` ou `profile`), `LINKEDIN_ORGANIZATION_ID`, `LINKEDIN_WRITES` (`no`, `page`, `me`, `both`), `LINKEDIN_PUBLIC_URL`, `LINKEDIN_API_VERSION`. Um token gerado à mão no portal de desenvolvedores pode ir em `LINKEDIN_ACCESS_TOKEN`, no lugar do login pelo navegador.

---

**In English:** [README.md](https://github.com/pepe-agent/plugins/blob/main/linkedin/README.md)
