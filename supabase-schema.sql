-- Premiação Reviver Help: votação por categoria com placar ao vivo
create table public.premiacao_config (
  id int primary key default 1 check (id = 1),
  votacao_aberta boolean not null default true,
  permitir_autovoto boolean not null default false
);
insert into public.premiacao_config default values;

create table public.premiacao_categorias (
  id int primary key,
  nome text not null,
  descricao text not null
);

create table public.premiacao_funcionarios (
  id serial primary key,
  nome text not null unique,
  email text not null unique
);

create table public.premiacao_votos (
  id bigserial primary key,
  categoria_id int not null references public.premiacao_categorias(id),
  eleitor_id int not null references public.premiacao_funcionarios(id),
  votado_id int not null references public.premiacao_funcionarios(id),
  criado_em timestamptz not null default now(),
  unique (categoria_id, eleitor_id)
);

create table public.premiacao_placar (
  categoria_id int not null references public.premiacao_categorias(id),
  funcionario_id int not null references public.premiacao_funcionarios(id),
  votos int not null default 0,
  primary key (categoria_id, funcionario_id)
);

alter table public.premiacao_config enable row level security;
alter table public.premiacao_categorias enable row level security;
alter table public.premiacao_funcionarios enable row level security;
alter table public.premiacao_votos enable row level security;
alter table public.premiacao_placar enable row level security;

-- Leitura pública só do que é público: categorias, placar e configuração.
-- E-mails e votos individuais não têm política de leitura.
create policy premiacao_config_ler on public.premiacao_config for select to anon, authenticated using (true);
create policy premiacao_categorias_ler on public.premiacao_categorias for select to anon, authenticated using (true);
create policy premiacao_placar_ler on public.premiacao_placar for select to anon, authenticated using (true);

-- Lista de nomes sem e-mail
create or replace function public.premiacao_nomes()
returns table (id int, nome text)
language sql stable security definer set search_path = public
as $$ select f.id, f.nome from public.premiacao_funcionarios f order by f.nome $$;

-- Entrar com o e-mail: devolve quem é e em quem já votou
create or replace function public.premiacao_entrar(p_email text)
returns json
language plpgsql stable security definer set search_path = public
as $$
declare f public.premiacao_funcionarios;
begin
  select * into f from public.premiacao_funcionarios where email = lower(trim(p_email));
  if not found then raise exception 'email_nao_encontrado'; end if;
  return json_build_object(
    'id', f.id, 'nome', f.nome,
    'votos', coalesce((select json_object_agg(v.categoria_id, v.votado_id)
                       from public.premiacao_votos v where v.eleitor_id = f.id), '{}'::json));
end $$;

-- Votar: 1 voto por pessoa por categoria, garantido no banco
create or replace function public.premiacao_votar(p_email text, p_categoria int, p_votado int)
returns json
language plpgsql volatile security definer set search_path = public
as $$
declare f public.premiacao_funcionarios; c public.premiacao_config; n int;
begin
  select * into c from public.premiacao_config where id = 1;
  if not c.votacao_aberta then raise exception 'votacao_encerrada'; end if;
  select * into f from public.premiacao_funcionarios where email = lower(trim(p_email));
  if not found then raise exception 'email_nao_encontrado'; end if;
  if not exists (select 1 from public.premiacao_categorias where id = p_categoria) then raise exception 'categoria_invalida'; end if;
  if not exists (select 1 from public.premiacao_funcionarios where id = p_votado) then raise exception 'pessoa_invalida'; end if;
  if p_votado = f.id and not c.permitir_autovoto then raise exception 'autovoto'; end if;

  insert into public.premiacao_votos (categoria_id, eleitor_id, votado_id)
  values (p_categoria, f.id, p_votado)
  on conflict (categoria_id, eleitor_id) do nothing;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'ja_votou'; end if;

  insert into public.premiacao_placar (categoria_id, funcionario_id, votos)
  values (p_categoria, p_votado, 1)
  on conflict (categoria_id, funcionario_id) do update set votos = premiacao_placar.votos + 1;
  return json_build_object('ok', true);
end $$;

revoke all on function public.premiacao_nomes() from public;
revoke all on function public.premiacao_entrar(text) from public;
revoke all on function public.premiacao_votar(text, int, int) from public;
grant execute on function public.premiacao_nomes() to anon, authenticated;
grant execute on function public.premiacao_entrar(text) to anon, authenticated;
grant execute on function public.premiacao_votar(text, int, int) to anon, authenticated;

alter publication supabase_realtime add table public.premiacao_placar, public.premiacao_config;

insert into public.premiacao_categorias (id, nome, descricao) values
(1, 'Podcast do Ano', 'A pessoa que mais manda áudios no WhatsApp.'),
(2, 'Modo Turbo', 'A pessoa mais acelerada, que faz mil coisas ao mesmo tempo.'),
(3, 'Missão Impossível', 'A pessoa que consegue resolver qualquer problema.'),
(4, 'Comediante do Ano', 'A pessoa mais engraçada, que faz todo mundo dar risada.'),
(5, 'Passarela Help', 'A pessoa mais estilosa e elegante da equipe.'),
(6, 'Movido a Café', 'A pessoa que não vive sem um cafezinho.'),
(7, 'Só Mais um Minutinho', 'A pessoa cujo minutinho nunca dura apenas um minuto.'),
(8, 'Memória de Elefante', 'A pessoa que lembra de tudo e não deixa ninguém esquecer nada.'),
(9, 'Google da Help', 'A pessoa que tem resposta para praticamente qualquer pergunta.'),
(10, 'Fiscal da Organização', 'A pessoa que gosta de tudo organizado, alinhado e no seu devido lugar.');
