# syntax=docker/dockerfile:1
###############################################################################
# Production image — gradapprove (Google Sheets grad-approval workflow)
#
# Tech stack : PHP 8.3 app that drives a Google Sheet (google/apiclient) — reads
#              applicant rows and emails professors for approval. A set of
#              endpoint scripts (scheduler.php cron entry, login/, showGroup.php,
#              get_cell/get_row/get_column/roleInfo/updateBatch/update_yes_no,
#              ...). Composer deps (google/apiclient, codeguy/upload) are built
#              in a first stage (vendor/ is not committed). NO SQL database;
#              storage is the Google Sheet itself (active endpoints do not write
#              local files).
# Web server : Apache (php:8.3-apache) — consistent with the fleet; no .htaccess.
#
# Authentication:
#   * There is NO server-side auth on the endpoints. login/index.php is a
#     CLIENT-SIDE Google Sign-In only and gates nothing on the server. Real
#     access control MUST be enforced at the ingress / reverse proxy
#     (Ansible-managed) — otherwise every read/mutate/email endpoint is open.
#     (Flagged for remediation; not changed here.)
#   * Google service-account credentials (credentials.json) are NOT baked in;
#     mount them at runtime (see .env.production.example). The app honors the
#     GOOGLE_APPLICATION_CREDENTIALS path override, defaulting to the mounted
#     ./credentials.json.
#   * No other secrets, no DB.
#
# Email: the app sends via PHP mail(); a working MTA / SMTP relay must be
# configured at deploy time or approval emails silently fail.
#
# Runs non-root (www-data) on unprivileged port 8080.
###############################################################################

# --- Stage 1: build Composer dependencies (vendor/) --------------------------
FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --ignore-platform-reqs --no-scripts \
        --prefer-dist --optimize-autoloader --no-interaction --no-progress

# --- Stage 2: runtime image --------------------------------------------------
FROM php:8.3-apache

# curl for the Google API client's HTTP transport (json/openssl are built-in).
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends libcurl4-openssl-dev; \
    docker-php-ext-install curl; \
    rm -rf /var/lib/apt/lists/*

# --- Apache modules (headers for parity; no .htaccess/rewrites in this app) ---
RUN set -eux; \
    a2enmod headers

# --- Run as a non-root user on an unprivileged port (8080) ---
RUN set -eux; \
    sed -ri 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf; \
    sed -ri 's/:80>/:8080>/' /etc/apache2/sites-available/000-default.conf

# --- Security hardening (suppress server tokens/signature, TRACE, ETag) ---
RUN set -eux; \
    { \
      echo 'ServerTokens Prod'; \
      echo 'ServerSignature Off'; \
      echo 'TraceEnable Off'; \
      echo 'FileETag None'; \
    } > /etc/apache2/conf-available/zzz-hardening.conf; \
    a2enconf zzz-hardening

# --- Docroot policy: no dir listing, parse .htaccess if any, log to
#     stdout/stderr for container log capture ---
RUN set -eux; \
    { \
      echo '<Directory /var/www/html>'; \
      echo '    Options -Indexes +FollowSymLinks'; \
      echo '    AllowOverride All'; \
      echo '    Require all granted'; \
      echo '</Directory>'; \
      echo 'ErrorLog /dev/stderr'; \
      echo 'CustomLog /dev/stdout combined'; \
    } > /etc/apache2/conf-available/zzz-docroot.conf; \
    a2enconf zzz-docroot

# --- Application code. .dockerignore excludes .ddev/, .git/, .env*,
#     credentials.json, vendor/ (rebuilt), the showserver.php debug script, and
#     the dev/test/old cruft (test_*, old_*, *.bak, "roles copy.php", the
#     unrelated "Spanish Aztec War" game HTML). ---
COPY --chown=www-data:www-data . /var/www/html/

# --- Composer vendor/ from the build stage ---
COPY --from=vendor --chown=www-data:www-data /app/vendor /var/www/html/vendor

# --- Permissions: read-only app tree owned by www-data (no local writes; the
#     app persists to the Google Sheet) ---
RUN set -eux; \
    find /var/www/html -type d -exec chmod 0755 {} +; \
    find /var/www/html -type f -exec chmod 0644 {} +; \
    chown -R www-data:www-data /var/run/apache2 /var/log/apache2 /var/lock; \
    chmod -R g=u /var/run/apache2 /var/log/apache2 /var/lock

USER www-data
EXPOSE 8080

# php:apache base CMD = apache2-foreground
