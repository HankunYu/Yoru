# Samba servers for Tests/SMBServerTests.swift; see run.sh.
FROM alpine:3.22
RUN apk add --no-cache samba python3 \
    && adduser -D -H yoru \
    && printf 'yoru-test\nyoru-test\n' | smbpasswd -a -s yoru
COPY fixtures.py /fixtures.py
RUN python3 /fixtures.py /srv && chmod -R a+rX /srv
COPY *.conf /etc/samba/
# CONF picks the server: plain, signed or sealed.
ENV CONF=plain
EXPOSE 445
CMD ["sh", "-c", "exec smbd --foreground --no-process-group --debug-stdout -s /etc/samba/$CONF.conf"]
