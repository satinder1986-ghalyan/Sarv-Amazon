# Barcode app (alag Supabase project wali copy)

## Setup (ek baar)
1. Apne email se supabase.com par **naya project** banayein.
2. Naye project ke **SQL Editor** me `sql/` ki files isi kram se chalayein: 01, 02, 03, 04, 05, 06, 07, 08, 09, 10 (ya ek hi baar `sql/FINAL_ALL_IN_ONE.sql`).
3. **Data copy:** `sql/OLD_PROJECT_export_data.sql` ko PURANE project ke SQL Editor me chalayein, result wala cell
   copy karke NAYE project ke SQL Editor me paste karke Run karein.
4. Naye project ke **Project Settings > API** se Project URL aur **anon / publishable** key lekar `www/config.js` me likhein.
5. `www/` folder ke andar ka sab kuch kisi bhi static hosting par daalein (GitHub Pages, Netlify, Cloudflare Pages),
   ya computer par `www/barcode.html` double click karke kholein.

## Zaroori chetavni: isme login nahi hai
Jiske paas site ka link hai (ya anon key), wo sab SKUs / POs dekh, badal aur **delete** kar sakta hai.
- Link kisi ko forward na karein, site search engine me na daalein.
- Jahan ho sake hosting par password lagayein (Netlify / Cloudflare me ye suvidha hai).
- Samay-samay par app me Settings > Database se backup (Export) le lein.
- `service_role` key kabhi `config.js` me na likhein.

## Dhyan dein
- Ye copy alag hai: yahan ya Sarv ERP me kiya badlav ek-doosre me **nahi** jata.
- Sarv ERP wali cheezein (launcher, login, offline cache, Android APK, update button) isme nahi hain.
- Free Supabase project kuch din use na hone par pause ho jata hai; dashboard se dobara chalu kar sakte hain.

## Free Local WhatsApp Bridge (optional, bina Make.com ke)
- `wa-bridge/START_WHATSAPP_BRIDGE.bat` par double-click karein (Node.js LTS required).
- App me **WhatsApp > Free Local Bridge** chunein, mobile WhatsApp se QR scan karein, aur **Pick Groups** se apne groups save karein — PO PDF aur auto-alerts free me send honge.

## Files
- `www/barcode.html` app, `www/Truck-load.html` truck load, `www/config.js` aapki keys, `www/no-login.js` login ki jagah.
- `wa-bridge/` aapke Windows laptop par WhatsApp automation bridge (`node_modules/` aur `.wwebjs_auth/` `.gitignore` me excluded hain).
- Baaki `.js` / `.css` app ke hisse hain (sticker, designer, QR, box ka hisaab, design). Folder poora saath rakhein.
