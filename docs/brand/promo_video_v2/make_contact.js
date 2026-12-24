// Writes build/contact.js: the WhatsApp number, the email and a QR code for the last card. The values come
// from the environment and stay out of git, because this repository is public.
const fs = require('fs'), path = require('path');
const qrcode = require(path.join(__dirname, '../../../dashboard/node_modules/qrcode-generator'));
const { CONTACT_WHATSAPP: whatsapp, CONTACT_EMAIL: email = '' } = process.env, q = qrcode(0, 'M');
q.addData(`https://wa.me/${whatsapp.replace(/\D/g, '')}`); q.make();
fs.writeFileSync(path.join(__dirname, 'build/contact.js'), `window.CONTACT = ${JSON.stringify({ whatsapp, email, qr: q.createSvgTag({ cellSize: 8, margin: 32, scalable: true }) })};\n`);
