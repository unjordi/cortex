# Usa cada archivo de una manera distinta.
bash corre.sh; bash -n solo-revisa.sh
mkdir -p /tmp/casa/hooks; cp hooks/copiado-y-corrido.sh hooks/solo-copiado.sh /tmp/casa/hooks/; bash /tmp/casa/hooks/copiado-y-corrido.sh
cat datos/*.txt "con espacio/nota.txt" LEEME.md; grep -q x solo-buscado.sh; ls hooks; (exec 3<>/dev/udp/127.0.0.1/9)   # hablar consigo misma no es usar la red
bash cotización.sh; ./directo.sh
mkdir -p /tmp/ajeno; echo 'echo ajeno' > /tmp/ajeno/homonimo.sh; bash /tmp/ajeno/homonimo.sh   # se llama igual que uno del repo, y no es una copia
cat fijos/1.txt fijos/2.txt fijos/3.txt   # todos los de la carpeta, por su nombre: nadie la lista
echo salida > solo-escrito.txt
