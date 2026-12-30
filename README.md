# Zauza Cozinha Vegana

Site da Zauza (Chapecó, SC) com compra pelo site e painel para o próprio Zauza cuidar de pedidos, produtos, categorias e clientes. O WhatsApp fica só para dúvidas.

- `index.html`: o site
- `admin/`: o painel (pedidos, produtos, categorias e clientes)
- `privacidade/`: política de privacidade
- `config.js`: endereço e chave pública do Supabase
- `supabase/schema.sql`: produtos, regras de acesso e fotos
- `supabase/categorias.sql`: categorias dos produtos (rodar depois do schema.sql)
- `supabase/pix-avisos.sql`: Pix, taxa de entrega e aviso de pedido novo (rodar por último)
- `pix.js` e `qr.js`: código Pix copia e cola e QR Code
- `supabase/clientes.sql`: clientes, pedidos e lista de avisos (rodar depois do schema.sql)

É tudo estático e fica hospedado na Vercel: cada envio para a branch `main` publica sozinho. Não precisa de build.

## Pix e avisos

Tudo é preenchido no painel, em Ajustes: chave Pix, nome, cidade, taxa de entrega em Chapecó e destino dos avisos. O Pix aparece com o valor assim que o cliente clica em Comprar; o pedido só é registrado, e o Zauza avisado, quando ele confirma a compra. Produto sem preço não tem Comprar, só "Perguntar". O site não confirma pagamento sozinho: confira no banco e marque como pago no painel.

## Liberar alguém no painel

1. No Supabase, em Authentication > Users > Add user > Create new user, cadastre o e-mail e uma senha, com "Auto Confirm User" marcado.
2. No SQL Editor, com o e-mail em minúsculas:

   ```sql
   insert into private.admins (email) values ('email@exemplo.com');
   ```

Para tirar o acesso: `delete from private.admins where email = 'email@exemplo.com';`

## "Esqueci a senha"

Em Authentication > URL Configuration, coloque o endereço do site em Site URL e o do painel (terminado em `/admin/`) em Redirect URLs.
