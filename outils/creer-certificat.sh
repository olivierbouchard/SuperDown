#!/usr/bin/env bash
# Crée le certificat auto-signé de développement « SuperDown Dev » dans le Trousseau
# de session, s'il n'y est pas déjà. macOS retient l'autorisation
# (Accessibilité pour les bancs, fichiers) selon la signature : avec ce certificat stable,
# elle reste d'une compilation à l'autre (la signature ad hoc la ferait perdre).
#
# Usage : outils/creer-certificat.sh [nom]   (nom par défaut : « SuperDown Dev »)
# macOS demande une fois le mot de passe de session (réglages de confiance).
set -euo pipefail
nom="${1:-SuperDown Dev}"
trousseau="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$nom\""; then
  echo "« $nom » existe déjà :"; security find-identity -v -p codesigning | grep "\"$nom\""; exit 0
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $nom
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

# Clé et certificat valables 10 ans.
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
  -config "$tmp/cert.cnf" -keyout "$tmp/cle.pem" -out "$tmp/cert.pem" 2>/dev/null

# Paquet PKCS#12 avec un mot de passe jetable, le temps de l'import.
mdp="$(openssl rand -hex 16)"
openssl pkcs12 -export -inkey "$tmp/cle.pem" -in "$tmp/cert.pem" -name "$nom" \
  -out "$tmp/cert.p12" -passout "pass:$mdp"

# Import ; seul codesign peut utiliser la clé sans demander.
security import "$tmp/cert.p12" -k "$trousseau" -P "$mdp" -T /usr/bin/codesign >/dev/null

# Confiance pour la signature de code (fenêtre de mot de passe de macOS).
security add-trusted-cert -r trustRoot -p codeSign -k "$trousseau" "$tmp/cert.pem"

security find-identity -v -p codesigning | grep "\"$nom\""
