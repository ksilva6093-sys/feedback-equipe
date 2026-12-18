# Sistema de Feedback da Equipe — GitHub Pages + Supabase

O site fica hospedado de graça no **GitHub Pages**. O login e os dados ficam no **Supabase**, que guarda as informações num banco Postgres com regras de acesso por perfil:

| Papel | O que vê e faz |
|---|---|
| **Administração** (você) | Tudo. É a única que cadastra usuários, define papéis e gera senha nova |
| **Coordenador** | Todos os colaboradores e feedbacks; cadastra critérios e equipes |
| **Supervisor** | Todos os colaboradores e feedbacks; cadastra colaboradores |
| **Colaborador** | Só o próprio perfil: feedbacks concluídos, ciência, comentário e autoavaliação |

**Recursos para todos:** cada pessoa pode colocar a própria foto, mudar o nome de exibição e escolher modo claro, escuro ou automático, tudo pela tela **Minha conta** (clique na sua foto ou nome no topo). O botão de sol/lua no topo troca o tema rapidinho.

**Só a administração:** muda o nome do sistema (hoje "Feedback da equipe") em **Acessos → Nome do sistema**.

Ninguém cria conta sozinho. A administração cadastra cada pessoa na aba **Acessos**, o sistema gera uma senha provisória, e a pessoa cria a própria senha no primeiro acesso.

As regras ficam **no banco**, não só na tela. Mesmo que alguém mexa no código do site, um colaborador não consegue ler os dados de outra pessoa.

## Arquivos

```
index.html          o sistema
config.js           endereço e chave pública do seu Supabase (você preenche)
logo.png            logo Aegea
vendor/supabase.js  biblioteca oficial do Supabase (v2.119.2), incluída para não depender de CDN
supabase/schema.sql cria tabelas, regras de acesso e os 26 critérios iniciais
supabase/functions/gerenciar-usuarios/index.ts
                    função do servidor que cadastra usuários e gera senhas (só para a administração)
```

## Passo a passo (cerca de 20 minutos)

### 1. Criar o projeto no Supabase
1. Crie uma conta em https://supabase.com e clique em **New project**.
2. Dê um nome (ex.: `feedback-cobranca`), crie uma senha forte para o banco e escolha a região **South America (São Paulo)**.
3. Espere o projeto ficar pronto (1 a 2 minutos).

### 2. Criar o banco
1. No menu lateral, abra **SQL Editor** → **New query**.
2. Cole todo o conteúdo de `supabase/schema.sql` e clique em **Run**.
3. Deve aparecer "Success". Pode rodar de novo sem problema: o script não duplica nada.

> Quer aceitar só e-mails da empresa? No `schema.sql`, procure "e-mail corporativo", tire o comentário das 3 linhas e ajuste o domínio antes de rodar.

### 3. Ajustar o login
Em **Authentication**:
1. **Sign In / Providers**: **desligue "Allow new users to sign up"**. Assim ninguém cria conta por fora, só a administração. Deixe o provedor **Email** ativado.
2. **URL Configuration**: em **Site URL**, coloque o endereço do site no GitHub Pages (passo 6), por exemplo `https://seu-usuario.github.io/feedback-equipe/`. Coloque o mesmo endereço em **Redirect URLs**. Isso faz o link de "Esqueci a senha" voltar para o site.

### 4. Criar a função de cadastro de usuários
O cadastro precisa de uma chave secreta que não pode ficar no site, por isso ele roda numa função dentro do Supabase.
1. No menu lateral, abra **Edge Functions** → **Deploy a new function** → **Via Editor**.
2. Dê o nome exato **`gerenciar-usuarios`**.
3. Apague o código de exemplo, cole todo o conteúdo de `supabase/functions/gerenciar-usuarios/index.ts` e clique em **Deploy function**.
4. Não precisa configurar nenhuma chave: o Supabase já entrega à função o endereço do projeto e a chave secreta.

> Se, ao cadastrar alguém, aparecer erro de sessão ou "Invalid JWT", abra a função → **Details** e desligue **Enforce JWT verification** (ou "Verify JWT"). É seguro: a própria função confere se quem chamou é da administração.

### 5. Preencher o config.js
Em **Project Settings → API** (ou **Data API / API Keys**), copie:
- **Project URL** → `supabaseUrl`
- a chave **anon public** (ou **publishable**) → `supabaseAnonKey`

Nunca use a chave **service_role** / **secret** no site.

### 6. Publicar no GitHub Pages
1. No GitHub, crie um repositório novo (ex.: `feedback-equipe`).
2. Clique em **Add file → Upload files** e envie **todo o conteúdo desta pasta**, mantendo as pastas `vendor` e `supabase`.
3. Vá em **Settings → Pages**. Em **Source**, escolha **Deploy from a branch**, depois a branch **main** e a pasta **/ (root)**. Salve.
4. Em 1 a 2 minutos o endereço aparece no topo da página (ex.: `https://seu-usuario.github.io/feedback-equipe/`).

> No plano gratuito do GitHub, o Pages exige repositório **público**. Não tem problema: o código não contém dados nem senhas, e a chave do `config.js` é pública por design. Os dados ficam no Supabase, protegidos pelas regras de acesso.

### 7. Criar o seu acesso de administradora
1. No Supabase, abra **Authentication → Users → Add user → Create new user**. Coloque seu e-mail e uma senha e marque **Auto Confirm User**.
2. Abra o **SQL Editor** e rode, trocando pelo seu e-mail:
   ```sql
   update public.usuarios set admin = true, papel = 'supervisor' where email = 'seu.email@empresa.com.br';
   ```
3. Entre no site com esse e-mail e senha. Agora você vê o Painel completo.

### 8. Cadastrar a equipe
1. Na aba **Colaboradores**, cadastre os colaboradores (nome, equipe, cargo).
2. Na aba **Acessos → Cadastrar usuário**, informe nome, e-mail e papel. Para colaborador, escolha também o cadastro dele, que liga a conta ao perfil.
3. O sistema mostra uma **senha provisória** e uma mensagem pronta. Clique em **Copiar mensagem** e envie para a pessoa por um canal seguro.
4. No primeiro acesso, a pessoa cria a própria senha.
5. Esqueceu a senha? Em **Acessos**, clique em **Nova senha** ao lado do nome, ou a pessoa usa "Esqueci a senha" na tela de entrada.
6. Para tirar o acesso de alguém, mude o papel para **Bloqueado**.

## Bom saber
- **Pausa por inatividade**: no plano gratuito, o Supabase pausa o projeto depois de uma semana sem uso e avisa por e-mail antes. Para voltar, basta abrir o painel do Supabase e clicar em **Resume project**; os dados continuam lá. Com uso semanal normal da equipe, isso não acontece. O plano Pro (US$ 25/mês) não pausa e tem backup diário.
- **Backup**: o plano gratuito não tem backup automático. De vez em quando, use **Baixar CSV** no Histórico, ou exporte as tabelas pelo **Table Editor** do Supabase.
- **Já rodou o schema.sql de uma versão anterior?** Rode o novo por cima: ele só acrescenta o que mudou (foto do perfil, nome do sistema etc.) e não apaga dados. Não precisa mexer na função gerenciar-usuarios.
- **Fotos**: são reduzidas no próprio aparelho para uma miniatura de cerca de 10 KB e guardadas no banco. Só a própria pessoa e a liderança veem.
- **Atualizar o site**: para trocar uma versão, envie o novo `index.html` pelo GitHub (**Add file → Upload files**). O `config.js` continua o mesmo.
- **LGPD**: são dados de desempenho de funcionários. Vale alinhar com TI e RH antes de colocar em uso.
