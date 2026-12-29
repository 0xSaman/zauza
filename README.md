# Zauza Cozinha Vegana

Site da Zauza (Chapecó, SC) com pedido pelo WhatsApp e painel para o próprio Zauza cuidar dos produtos.

- `index.html`: o site
- `admin/`: o painel (título, foto, descrição, preço, categoria, ocultar, excluir)
- `config.js`: endereço e chave pública do Supabase
- `supabase/schema.sql`: tabelas, regras de acesso e produtos iniciais

É tudo estático e fica hospedado na Vercel: cada envio para a branch `main` publica sozinho. Não precisa de build.

## Liberar alguém no painel

1. No Supabase, em Authentication > Users > Add user > Create new user, cadastre o e-mail e uma senha, com "Auto Confirm User" marcado.
2. No SQL Editor, com o e-mail em minúsculas:

   ```sql
   insert into private.admins (email) values ('email@exemplo.com');
   ```

Para tirar o acesso: `delete from private.admins where email = 'email@exemplo.com';`

## "Esqueci a senha"

Em Authentication > URL Configuration, coloque o endereço do site em Site URL e o do painel (terminado em `/admin/`) em Redirect URLs.
