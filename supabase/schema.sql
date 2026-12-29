-- Zauza: produtos do site e painel administrativo. Pode ser executado mais de uma vez.

create schema if not exists private;

-- Só os e-mails desta tabela conseguem editar. Ela não é acessível pela API.
create table if not exists private.admins (
  email text primary key check (email = lower(email))
);
alter table private.admins enable row level security;

create or replace function private.eh_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.users u
    join private.admins a on a.email = lower(u.email)
    where u.id = (select auth.uid()) and u.email_confirmed_at is not null
  );
$$;
revoke all on function private.eh_admin() from public;
grant usage on schema private to authenticated;
grant execute on function private.eh_admin() to authenticated;

-- O painel chama esta função para saber se quem entrou tem permissão.
create or replace function public.sou_admin() returns boolean
language sql stable security invoker set search_path = '' as $$ select private.eh_admin(); $$;
revoke all on function public.sou_admin() from public, anon;
grant execute on function public.sou_admin() to authenticated;

create table if not exists public.produtos (
  id uuid primary key default gen_random_uuid(),
  titulo text not null check (char_length(btrim(titulo)) between 1 and 80),
  descricao text not null default '' check (char_length(descricao) <= 300),
  preco numeric(10,2) check (preco > 0),          -- vazio = "Consultar"
  foto text check (char_length(foto) <= 500),
  categoria text not null default '' check (char_length(categoria) <= 40),
  visivel boolean not null default true,
  ordem integer not null default 1000,
  criado_em timestamptz not null default now()
);
alter table public.produtos enable row level security;
revoke all on public.produtos from anon, authenticated;
grant select on public.produtos to anon;
grant select, insert, update, delete on public.produtos to authenticated;

drop policy if exists "site le visiveis" on public.produtos;
drop policy if exists "logado le" on public.produtos;
drop policy if exists "admin cria" on public.produtos;
drop policy if exists "admin edita" on public.produtos;
drop policy if exists "admin apaga" on public.produtos;
create policy "site le visiveis" on public.produtos for select to anon using (visivel);
create policy "logado le" on public.produtos for select to authenticated using (visivel or (select private.eh_admin()));
create policy "admin cria" on public.produtos for insert to authenticated with check ((select private.eh_admin()));
create policy "admin edita" on public.produtos for update to authenticated using ((select private.eh_admin())) with check ((select private.eh_admin()));
create policy "admin apaga" on public.produtos for delete to authenticated using ((select private.eh_admin()));

-- Fotos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('produtos', 'produtos', true, 3145728, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists "zauza fotos ver" on storage.objects;
drop policy if exists "zauza fotos enviar" on storage.objects;
drop policy if exists "zauza fotos apagar" on storage.objects;
create policy "zauza fotos ver" on storage.objects for select to authenticated using (bucket_id = 'produtos' and (select private.eh_admin()));
create policy "zauza fotos enviar" on storage.objects for insert to authenticated with check (bucket_id = 'produtos' and (select private.eh_admin()));
create policy "zauza fotos apagar" on storage.objects for delete to authenticated using (bucket_id = 'produtos' and (select private.eh_admin()));

-- Produtos iniciais (só entram se a tabela estiver vazia)
insert into public.produtos (ordem, categoria, titulo, descricao, preco, foto)
select * from (values
 (10,'Cogumelos','Cogumelos frescos','Variedades da colheita da semana.',null::numeric,'img/cinza.jpg'),
 (20,'Vidros','Cogumelos em conserva','Mix de cogumelos, vinagre de maçã orgânico e especiarias. 200 ml.',35,'img/conserva.jpg'),
 (30,'Risotos e canja','Risoto de cogumelos','Kit desidratado com arroz arbóreo. Serve 2.',28.9,'img/arboreo.jpg'),
 (40,'Risotos e canja','Risoto integral 8 grãos','Kit desidratado com cogumelos e legumes. Serve 2.',28.9,'img/graos.jpg'),
 (50,'Vidros','Pesto de tomate seco','Com um toque de basílico. Vidro de 200 ml.',35,'img/tomate.jpg'),
 (60,'Vidros','Pesto de manjericão','Azeite de oliva, castanha de caju e sal marinho. 200 ml.',35,'img/manjericao.jpg'),
 (70,'Vidros','Antepasto de tremoço','Pasta pronta com azeite, alho, salsa e azeitona. 200 ml.',35,'img/tremoco.jpg'),
 (80,'Risotos e canja','Canja de cogumelos e quinoa','Kit desidratado, pronto em 20 minutos. Serve 2.',26.9,'img/canja.jpg'),
 (90,'Congelados e tofu','Burgers congelados','Os burgers da casa para fazer na sua chapa.',null,'img/classico.jpg'),
 (100,'Congelados e tofu','Lasanha de cogumelos','Gratinada, com cogumelos do nosso cultivo.',null,'img/lasanha.jpg'),
 (110,'Congelados e tofu','Tofu artesanal','Feito pela Zauza, para grelhar, assar ou refogar.',null,null),
 (120,'Extratos','Extrato de juba de leão','Extrato duplo, em água e álcool. Frasco de 30 ml.',null,'img/extrato.jpg')
) v where not exists (select 1 from public.produtos);
