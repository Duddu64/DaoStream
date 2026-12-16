FROM dockurr/strfry:latest

# Garante Python 3 disponível para o plugin writePolicy (funciona em imagens Alpine ou Debian)
RUN if command -v apk >/dev/null 2>&1; then \
        apk add --no-cache python3; \
    elif command -v apt-get >/dev/null 2>&1; then \
        apt-get update && apt-get install -y --no-install-recommends python3 && rm -rf /var/lib/apt/lists/*; \
    fi

RUN mkdir -p /app/strfry-db /etc/strfry-policy

COPY strfry.conf /etc/strfry.conf
COPY policy/daostream_policy.py /etc/strfry-policy/daostream_policy.py
RUN chmod +x /etc/strfry-policy/daostream_policy.py

EXPOSE 7777
CMD ["strfry", "--config=/etc/strfry.conf", "relay"]
