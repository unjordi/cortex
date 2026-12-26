# Usa cada archivo de una manera distinta.
bash corre.sh; bash -n solo-revisa.sh
mkdir -p /tmp/casa/hooks; cp hooks/copiado-y-corrido.sh hooks/solo-copiado.sh /tmp/casa/hooks/; bash /tmp/casa/hooks/copiado-y-corrido.sh
cat datos/*.txt "con espacio/nota.txt" LEEME.md; grep -q x solo-buscado.sh; ls hooks; (exec 3<>/dev/udp/127.0.0.1/9)   # hablar consigo misma no es usar la red
