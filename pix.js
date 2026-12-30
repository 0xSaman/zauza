// Monta o código "Pix copia e cola" no padrão do Banco Central (BR Code estático) e o QR Code.
window.PIX = (() => {
  const limpa = (t, n) => String(t).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^A-Za-z0-9 .-]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, n).trim();
  const campo = (id, v) => id + String(v.length).padStart(2, '0') + v;
  function crc(t) {
    let c = 0xffff;
    for (const x of t) { c ^= x.charCodeAt(0) << 8; for (let i = 0; i < 8; i++) c = (c & 0x8000 ? (c << 1) ^ 0x1021 : c << 1) & 0xffff; }
    return c.toString(16).toUpperCase().padStart(4, '0');
  }
  // pix = {chave, nome, cidade}; valor em reais (opcional); ref identifica o pedido no extrato
  function codigo(pix, valor, ref) {
    const t = campo('00', '01') + campo('26', campo('00', 'br.gov.bcb.pix') + campo('01', pix.chave)) + campo('52', '0000') + campo('53', '986')
      + (valor > 0 ? campo('54', Number(valor).toFixed(2)) : '') + campo('58', 'BR') + campo('59', limpa(pix.nome, 25)) + campo('60', limpa(pix.cidade, 15))
      + campo('62', campo('05', String(ref || '').replace(/[^A-Za-z0-9]/g, '').slice(0, 25) || '***')) + '6304';
    return t + crc(t);
  }
  function qr(texto) { const q = qrcode(0, 'M'); q.addData(texto); q.make(); return q.createSvgTag({ cellSize: 4, margin: 16, scalable: true }); }
  return { codigo, qr };
})();
