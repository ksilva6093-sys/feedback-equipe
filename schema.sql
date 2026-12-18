-- =====================================================================
-- Sistema de Feedback da Equipe — banco de dados (Supabase / Postgres)
-- Rode este arquivo inteiro UMA vez no SQL Editor do Supabase.
-- Ele cria as tabelas, as regras de acesso (RLS) e os critérios iniciais.
-- =====================================================================

-- ---------- Tabelas ----------
create table if not exists public.usuarios (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  nome text not null default '',
  papel text not null default 'pendente'
    check (papel in ('pendente','colaborador','supervisor','coordenador','bloqueado')),
  admin boolean not null default false,          -- administração do sistema: cadastra usuários
  trocar_senha boolean not null default false,   -- pede senha nova no próximo login
  criado_em timestamptz not null default now(),
  ultimo_acesso timestamptz
);
alter table public.usuarios add column if not exists trocar_senha boolean not null default false;
alter table public.usuarios add column if not exists foto text;           -- foto do perfil (miniatura JPEG em data URL)
alter table public.usuarios add column if not exists foto_em timestamptz;
alter table public.usuarios drop constraint if exists usuarios_foto_ok;
alter table public.usuarios add constraint usuarios_foto_ok
  check (foto is null or (foto like 'data:image/%' and length(foto) < 300000));

-- Configurações gerais do sistema (ex.: nome que aparece no topo)
create table if not exists public.configuracoes (
  chave text primary key,
  valor text not null default '',
  editado_em timestamptz not null default now()
);

create table if not exists public.equipes (
  id text primary key,
  nome text not null,
  ordem int not null default 0
);

create table if not exists public.criterios (
  id text primary key default gen_random_uuid()::text,
  titulo text not null,
  descricao text not null default '',
  grupo text not null default 'Geral',
  tipo text not null default 'escala' check (tipo in ('escala','simnao','meta')),
  peso int not null default 1 check (peso between 1 and 3),
  unidade text not null default '',
  sentido text not null default 'maior' check (sentido in ('maior','menor')),
  equipes text[] not null default '{}',          -- vazio = vale para todas
  ativo boolean not null default true,
  ordem int not null default 0,
  criado_em timestamptz not null default now()
);

create table if not exists public.colaboradores (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  equipe text references public.equipes(id),
  cargo text not null default '',
  matricula text not null default '',
  admissao date,
  supervisor_id uuid references public.usuarios(id) on delete set null,
  usuario_id uuid unique references public.usuarios(id) on delete set null,  -- conta de acesso do próprio colaborador
  ativo boolean not null default true,
  criado_por uuid references public.usuarios(id) on delete set null,
  criado_em timestamptz not null default now()
);

create table if not exists public.avaliacoes (
  id uuid primary key default gen_random_uuid(),
  colaborador_id uuid not null references public.colaboradores(id) on delete cascade,
  status text not null default 'Rascunho' check (status in ('Rascunho','Concluída')),
  data_feedback date,
  dados jsonb not null default '{}'::jsonb,      -- critérios, notas, textos e plano de ação
  criado_por uuid references public.usuarios(id) on delete set null,
  criado_em timestamptz not null default now(),
  editado_por uuid references public.usuarios(id) on delete set null,
  editado_em timestamptz not null default now()
);

create table if not exists public.ciencias (
  avaliacao_id uuid primary key references public.avaliacoes(id) on delete cascade,
  usuario_id uuid not null references public.usuarios(id) on delete cascade,
  comentario text not null default '',
  em timestamptz not null default now(),
  editado_em timestamptz not null default now()
);

create table if not exists public.autoavaliacoes (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null default auth.uid() references public.usuarios(id) on delete cascade,
  status text not null default 'Rascunho' check (status in ('Rascunho','Enviada')),
  dados jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now(),
  editado_em timestamptz not null default now(),
  enviada_em timestamptz
);

create index if not exists avaliacoes_colab_idx on public.avaliacoes(colaborador_id);
create index if not exists auto_usuario_idx on public.autoavaliacoes(usuario_id);

-- ---------- Funções de apoio (quem é quem) ----------
create or replace function public.meu_papel() returns text
language sql stable security definer set search_path = public as $$
  select papel from public.usuarios where id = auth.uid()
$$;

create or replace function public.eh_lider() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios
                 where id = auth.uid() and (admin or papel in ('supervisor','coordenador')))
$$;

create or replace function public.eh_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios
                 where id = auth.uid() and (admin or papel = 'coordenador'))
$$;

create or replace function public.eh_superadmin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios where id = auth.uid() and admin)
$$;

create or replace function public.eh_ativo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios
                 where id = auth.uid() and (admin or papel in ('colaborador','supervisor','coordenador')))
$$;

create or replace function public.meu_colaborador() returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.colaboradores where usuario_id = auth.uid() and ativo
$$;

-- ---------- Toda conta nova nasce "pendente" (a função gerenciar-usuarios define o papel) ----------
create or replace function public.novo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- Para aceitar só e-mails da empresa, tire o comentário das 3 linhas abaixo e ajuste o domínio:
  -- if new.email not ilike '%@aegea.com.br' then
  --   raise exception 'Use seu e-mail corporativo';
  -- end if;
  insert into public.usuarios (id, email, nome)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'nome', split_part(new.email,'@',1)))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists ao_criar_login on auth.users;
create trigger ao_criar_login after insert on auth.users
  for each row execute function public.novo_usuario();

-- Só a administração muda papel; ninguém se promove sozinho
create or replace function public.protege_papel() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- SQL Editor do Supabase (sem usuário logado) e a liberação automática abaixo podem alterar
  if auth.uid() is null or current_setting('app.libera', true) = '1' then
    return new;
  end if;
  if (new.papel is distinct from old.papel or new.admin is distinct from old.admin
      or new.email is distinct from old.email) and not public.eh_superadmin() then
    raise exception 'Sem permissão para alterar papel';
  end if;
  return new;
end $$;

drop trigger if exists protege_papel on public.usuarios;
create trigger protege_papel before update on public.usuarios
  for each row execute function public.protege_papel();

-- Ao vincular uma conta "pendente" a um colaborador, ela passa a "colaborador"
create or replace function public.libera_colaborador() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.usuario_id is not null and new.usuario_id is distinct from coalesce(old.usuario_id, '00000000-0000-0000-0000-000000000000'::uuid) then
    perform set_config('app.libera', '1', true);
    update public.usuarios set papel = 'colaborador'
     where id = new.usuario_id and papel = 'pendente' and not admin;
    perform set_config('app.libera', '0', true);
  end if;
  return new;
end $$;

drop trigger if exists libera_colaborador on public.colaboradores;
create trigger libera_colaborador after insert or update of usuario_id on public.colaboradores
  for each row execute function public.libera_colaborador();

-- ---------- Regras de acesso (Row Level Security) ----------
alter table public.usuarios       enable row level security;
alter table public.equipes        enable row level security;
alter table public.criterios      enable row level security;
alter table public.colaboradores  enable row level security;
alter table public.avaliacoes     enable row level security;
alter table public.ciencias       enable row level security;
alter table public.autoavaliacoes enable row level security;
alter table public.configuracoes  enable row level security;

-- configuracoes: todos leem (o nome aparece até na tela de entrada); só a administração altera
drop policy if exists config_ver on public.configuracoes;
create policy config_ver on public.configuracoes for select to anon, authenticated using (true);
drop policy if exists config_alterar on public.configuracoes;
create policy config_alterar on public.configuracoes for all to authenticated
  using (public.eh_superadmin()) with check (public.eh_superadmin());

-- usuarios: cada um vê a si; liderança vê todos; cada um atualiza o próprio nome/acesso; administração muda papéis
drop policy if exists usuarios_ver on public.usuarios;
create policy usuarios_ver on public.usuarios for select to authenticated
  using (id = auth.uid() or public.eh_lider());
drop policy if exists usuarios_editar on public.usuarios;
create policy usuarios_editar on public.usuarios for update to authenticated
  using (id = auth.uid() or public.eh_superadmin()) with check (id = auth.uid() or public.eh_superadmin());

-- equipes e critérios: todos os usuários liberados leem; coordenação altera
drop policy if exists equipes_ver on public.equipes;
create policy equipes_ver on public.equipes for select to authenticated using (public.eh_ativo());
drop policy if exists equipes_alterar on public.equipes;
create policy equipes_alterar on public.equipes for all to authenticated
  using (public.eh_admin()) with check (public.eh_admin());

drop policy if exists criterios_ver on public.criterios;
create policy criterios_ver on public.criterios for select to authenticated using (public.eh_ativo());
drop policy if exists criterios_alterar on public.criterios;
create policy criterios_alterar on public.criterios for all to authenticated
  using (public.eh_admin()) with check (public.eh_admin());

-- colaboradores: liderança vê e altera todos; o colaborador vê só o próprio cadastro
drop policy if exists colab_ver on public.colaboradores;
create policy colab_ver on public.colaboradores for select to authenticated
  using (public.eh_lider() or usuario_id = auth.uid());
drop policy if exists colab_alterar on public.colaboradores;
create policy colab_alterar on public.colaboradores for all to authenticated
  using (public.eh_lider()) with check (public.eh_lider());

-- avaliacoes: liderança vê e altera todas; o colaborador vê só as próprias concluídas
drop policy if exists aval_ver on public.avaliacoes;
create policy aval_ver on public.avaliacoes for select to authenticated
  using (public.eh_lider() or (status = 'Concluída' and colaborador_id = public.meu_colaborador()));
drop policy if exists aval_alterar on public.avaliacoes;
create policy aval_alterar on public.avaliacoes for all to authenticated
  using (public.eh_lider()) with check (public.eh_lider());

-- ciencias: o colaborador registra a dele (só em feedback próprio e concluído); liderança lê
drop policy if exists ciencia_ver on public.ciencias;
create policy ciencia_ver on public.ciencias for select to authenticated
  using (usuario_id = auth.uid() or public.eh_lider());
drop policy if exists ciencia_criar on public.ciencias;
create policy ciencia_criar on public.ciencias for insert to authenticated
  with check (usuario_id = auth.uid() and exists (select 1 from public.avaliacoes a
    where a.id = avaliacao_id and a.status = 'Concluída' and a.colaborador_id = public.meu_colaborador()));
drop policy if exists ciencia_editar on public.ciencias;
create policy ciencia_editar on public.ciencias for update to authenticated
  using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- autoavaliacoes: o colaborador cria e edita as próprias enquanto rascunho; liderança lê as enviadas
drop policy if exists auto_ver on public.autoavaliacoes;
create policy auto_ver on public.autoavaliacoes for select to authenticated
  using (usuario_id = auth.uid() or (status = 'Enviada' and public.eh_lider()));
drop policy if exists auto_criar on public.autoavaliacoes;
create policy auto_criar on public.autoavaliacoes for insert to authenticated
  with check (usuario_id = auth.uid() and public.meu_colaborador() is not null);
drop policy if exists auto_editar on public.autoavaliacoes;
create policy auto_editar on public.autoavaliacoes for update to authenticated
  using (usuario_id = auth.uid() and status = 'Rascunho') with check (usuario_id = auth.uid());
drop policy if exists auto_apagar on public.autoavaliacoes;
create policy auto_apagar on public.autoavaliacoes for delete to authenticated
  using (usuario_id = auth.uid() and status = 'Rascunho');

grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
revoke all on all tables in schema public from anon;
grant select on public.configuracoes to anon;

-- ---------- Dados iniciais: equipes e critérios da planilha ----------
insert into public.configuracoes (chave, valor) values ('titulo', 'Feedback da equipe')
on conflict (chave) do nothing;

insert into public.equipes (id, nome, ordem) values
  ('Campo','Equipe de Campo',1), ('Interna','Equipe Interna',2)
on conflict (id) do nothing;

insert into public.criterios (id, titulo, descricao, grupo, tipo, peso, unidade, equipes, ordem) values
 ('jornada','Cumprimento da jornada','Pontualidade, cumprimento dos horários, intervalos e procedimentos de registro.','Comportamento','simnao',1,'','{}',1),
 ('assiduidade','Assiduidade','Frequência e ocorrências de faltas, considerando justificativas e regras internas.','Comportamento','escala',1,'','{}',2),
 ('comAusencias','Comunicação de ausências','Comunicação tempestiva e adequada de imprevistos e ausências.','Comportamento','escala',1,'','{}',3),
 ('comprometimento','Comprometimento','Responsabilidade com atividades, prazos e compromissos assumidos.','Comportamento','escala',1,'','{}',4),
 ('postura','Postura profissional','Respeito, ética, equilíbrio e conduta no ambiente de trabalho.','Comportamento','escala',1,'','{}',5),
 ('equipe','Trabalho em equipe','Colaboração, respeito aos papéis e contribuição para o resultado coletivo.','Comportamento','escala',1,'','{}',6),
 ('proatividade','Proatividade','Iniciativa para antecipar problemas, propor soluções e buscar melhorias.','Comportamento','escala',1,'','{}',7),
 ('aberturaFb','Abertura a feedbacks','Capacidade de ouvir orientações e transformar feedback em melhoria prática.','Comportamento','escala',1,'','{}',8),
 ('visitas','Produtividade de visitas','Visitas realizadas no período frente à meta e à carteira recebida.','Função — Campo','meta',2,'visitas','{Campo}',9),
 ('negociacoes','Resultado em negociações','Quantidade e valor das negociações realizadas no período.','Função — Campo','escala',2,'','{Campo}',10),
 ('conversao','Conversão de visitas','Relação entre visitas efetivas e negociações geradas; considerar perfil e potencial da carteira.','Função — Campo','escala',1,'','{Campo}',11),
 ('rotaField','Cumprimento da rota no Field','Execução da programação, atualização do sistema e justificativa de desvios.','Função — Campo','escala',1,'','{Campo}',12),
 ('registros','Qualidade dos registros','Completude, clareza e confiabilidade das informações e evidências registradas.','Função — Campo','escala',1,'','{Campo}',13),
 ('abordagem','Qualidade da abordagem','Comunicação, argumentação, escuta e postura no atendimento ao cliente.','Função — Campo','escala',1,'','{Campo}',14),
 ('arrecadacao','Foco em arrecadação','Acompanhamento das entradas e pagamentos decorrentes das negociações realizadas.','Função — Campo','escala',1,'','{Campo}',15),
 ('integracao','Integração com a equipe administrativa','Qualidade das informações encaminhadas, colaboração e alinhamento com o Backoffice.','Função — Campo','escala',1,'','{Campo}',16),
 ('problemas','Resolução de problemas','Capacidade de conduzir situações em campo e acionar apoio de forma adequada.','Função — Campo','escala',1,'','{Campo}',17),
 ('demandas','Atenção às demandas','Compreensão das solicitações, conferência das informações e execução correta.','Função — Interna','escala',1,'','{Interna}',18),
 ('tempo','Gestão do tempo','Organização da rotina, produtividade e cumprimento dos prazos acordados.','Função — Interna','escala',1,'','{Interna}',19),
 ('comunicacao','Comunicação','Clareza, objetividade, cordialidade e retorno no tempo adequado.','Função — Interna','escala',1,'','{Interna}',20),
 ('qualidade','Qualidade das entregas','Precisão, consistência e redução de erros e retrabalho.','Função — Interna','escala',2,'','{Interna}',21),
 ('priorizacao','Priorização','Identificação de urgências, impacto e sequência adequada das atividades.','Função — Interna','escala',1,'','{Interna}',22),
 ('dono','Senso de dono','Acompanhamento das demandas até a conclusão, sem depender de cobranças constantes.','Função — Interna','escala',1,'','{Interna}',23),
 ('organizacao','Organização e controle','Gestão de pendências, arquivos, informações e acompanhamento das atividades.','Função — Interna','escala',1,'','{Interna}',24),
 ('processos','Conhecimento dos processos','Domínio das rotinas, regras e procedimentos da área.','Função — Interna','escala',1,'','{Interna}',25),
 ('melhoria','Melhoria contínua','Identificação de falhas, sugestões e antecipação de necessidades.','Função — Interna','escala',1,'','{Interna}',26)
on conflict (id) do nothing;

-- =====================================================================
-- PRIMEIRO ACESSO: crie a sua conta em Authentication > Users > Add user
-- ("Create new user", marcando "Auto Confirm User") e depois rode a linha
-- abaixo, com o seu e-mail, para virar administradora do sistema:
--
--   update public.usuarios set admin = true, papel = 'supervisor' where email = 'seu.email@empresa.com.br';
-- =====================================================================
