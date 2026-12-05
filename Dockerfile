# syntax=docker/dockerfile:1
# BrusselsExplorer : site statique (HTML/CSS/JS sans build) servi par nginx non-root sur le port 8080.
FROM nginxinc/nginx-unprivileged:alpine

COPY brussels-explorer/ /srv/site/

# En-têtes de sécurité, inclus dans chaque bloc location : un add_header dans un location
# annule tous ceux hérités du bloc server.
# CSP construite depuis ce que la page charge réellement :
#   - Google Fonts (Roboto, Gelasio)                     → style-src, font-src
#   - API Open Data de la Ville de Bruxelles (fetch)     → connect-src
#   - iframes Google Maps et Street View                 → frame-src
#   - Cloudflare Web Analytics, s'il est activé          → script-src, connect-src
# Permissions-Policy laisse accelerometer et gyroscope : les iframes Street View les demandent (allow="…").
COPY <<'EOF' /etc/nginx/snippets/site-headers.conf
add_header Content-Security-Policy "default-src 'self'; script-src 'self' https://static.cloudflareinsights.com; style-src 'self' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; img-src 'self' data:; connect-src 'self' https://opendata.brussels.be https://cloudflareinsights.com; frame-src https://www.google.com; frame-ancestors 'self'; form-action 'self'; base-uri 'self'; object-src 'none'" always;
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Permissions-Policy "camera=(), microphone=(), geolocation=(), payment=()" always;
add_header Cross-Origin-Opener-Policy "same-origin" always;
add_header Strict-Transport-Security $site_hsts always;
EOF

COPY <<'EOF' /etc/nginx/conf.d/default.conf
# Aucun port n'est publié : seul cloudflared, sur le réseau Docker privé, joint ce conteneur.
# L'IP du visiteur qu'il transmet dans CF-Connecting-IP est donc fiable pour les logs.
set_real_ip_from 10.0.0.0/8;
set_real_ip_from 172.16.0.0/12;
set_real_ip_from 192.168.0.0/16;
real_ip_header CF-Connecting-IP;

# HSTS seulement quand le visiteur est arrivé en HTTPS chez Cloudflare (pas en test local).
map $http_x_forwarded_proto $site_hsts {
    https   "max-age=31536000";
    default "";
}

server {
    listen 8080;
    server_name _;
    root /srv/site;
    index index.html;
    server_tokens off;

    gzip on;
    gzip_vary on;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types text/css application/javascript text/javascript application/json image/svg+xml;

    # Fichiers cachés (.git, .env…) : jamais servis.
    location ~ /\. {
        return 404;
    }

    # La page est dans html/index.html. Servie aussi à la racine : ses liens relatifs
    # (../css, ../js, ../images) y retombent sur /css, /js, /images.
    location = / {
        include /etc/nginx/snippets/site-headers.conf;
        add_header Cache-Control "no-cache" always;
        try_files /html/index.html =404;
    }

    # Images à nom fixe : cache d'une semaine.
    location ~* \.(?:jpe?g|png|gif|webp|avif|svg|ico)$ {
        include /etc/nginx/snippets/site-headers.conf;
        add_header Cache-Control "public, max-age=604800" always;
        try_files $uri =404;
    }

    # Pages, CSS et JS à nom fixe : revalidés à chaque visite, une mise à jour se voit tout de suite.
    location / {
        include /etc/nginx/snippets/site-headers.conf;
        add_header Cache-Control "no-cache" always;
        try_files $uri $uri/ =404;
    }
}
EOF

RUN nginx -t

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s \
    CMD wget -qO /dev/null http://127.0.0.1:8080/ || exit 1
