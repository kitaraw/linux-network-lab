# Сети в Linux

Работа выполнена на Ubuntu 24.04 LTS. В первых четырёх частях использованы машины ws1 и ws2. В частях 5–8 использованы ws11, r1, r2, ws21 и ws22.

Машине ws1 назначен адрес 192.168.100.10/16, а машине ws2 — адрес 172.24.116.8/12. На ws11 настроен адрес 10.10.0.2/18. Маршрутизатор r1 использует адреса 10.10.0.1/18 и 10.100.0.11/16. На r2 настроены адреса 10.100.0.12/16 и 10.20.0.1/26. Машина ws21 получила адрес 10.20.0.2/26, а ws22 — 10.20.0.10/26.

В первой сети работают ws1 и ws2. В расширенной сети ws11 подключена к r1, r1 соединён с r2, а к r2 подключены ws21 и ws22.

## Часть 1. IP-адресация и ipcalc

### 1.1. Сети и маски

Для адреса 192.167.38.54/13 маска равна 255.248.0.0. Размер блока в третьем октете: 256 − 248 = 8; число 38 попадает в блок 32–39. Следовательно, адрес сети — 192.160.0.0/13, первый хост — 192.160.0.1, последний хост — 192.167.255.254, broadcast — 192.167.255.255.

**Расчёт сети 192.167.38.54/13**

    ipcalc 192.167.38.54/13

<!-- AUTO:SHOT:p1-network -->

Преобразование масок:

- 255.255.255.0 = /24 = 11111111.11111111.11111111.00000000;
- /15 = 255.254.0.0;
- 255.255.255.240 = /28 = 11111111.11111111.11111111.11110000.

Границы сети для 12.167.38.4:

Для адреса 12.167.38.4 диапазоны получаются такими. При маске /8 сеть начинается с 12.0.0.0, первый адрес хоста — 12.0.0.1, последний — 12.255.255.254, broadcast — 12.255.255.255. При маске /16 сеть начинается с 12.167.0.0, первый адрес хоста — 12.167.0.1, последний — 12.167.255.254, broadcast — 12.167.255.255. При маске /23 сеть начинается с 12.167.38.0, первый адрес хоста — 12.167.38.1, последний — 12.167.39.254, broadcast — 12.167.39.255. При маске /4 сеть начинается с 0.0.0.0, первый адрес хоста — 0.0.0.1, последний — 15.255.255.254, broadcast — 15.255.255.255.

### 1.2. localhost

Весь диапазон 127.0.0.0/8 является loopback. Поэтому к приложению на localhost можно обратиться по 127.0.0.1, 127.0.0.2 и 127.1.0.1. Адреса 194.34.23.100 и 128.0.0.1 loopback не являются.

**Loopback 127.0.0.1**

    ping -c 3 127.0.0.1

<!-- AUTO:SHOT:p1-localhost-127-0-0-1 -->

**Loopback 127.0.0.2**

    ping -c 3 127.0.0.2

<!-- AUTO:SHOT:p1-localhost-127-0-0-2 -->

**Loopback 127.1.0.1**

    ping -c 3 127.1.0.1

<!-- AUTO:SHOT:p1-localhost-127-1-0-1 -->

### 1.3. Диапазоны и сегменты сети

Частные диапазоны IPv4: 10.0.0.0/8, 172.16.0.0/12 и 192.168.0.0/16.

Частные адреса: 10.0.0.45, 192.168.4.2, 172.20.250.4, 172.16.255.255, 10.10.10.10.

Публичные адреса: 134.43.0.2, 172.0.2.1, 192.172.0.1, 172.68.0.2, 192.169.168.1.

Для 10.10.0.0/18 диапазон хостов — 10.10.0.1–10.10.63.254. Из данных адресов шлюза подходят 10.10.0.2, 10.10.10.10 и 10.10.1.255. Адреса 10.0.0.1 и 10.10.100.1 не входят в сеть.

**Диапазон сети 10.10.0.0/18**

    ipcalc 10.10.0.0/18

<!-- AUTO:SHOT:p1-gateway -->

## Часть 2. Статическая маршрутизация между двумя машинами

### 2.1. Интерфейсы, Netplan и адреса

Для ws1 и ws2 в Netplan заданы адреса лабораторных интерфейсов и маршруты из задания.

#### ws1

1. Определён внутренний интерфейс.

**Интерфейсы ws1**

        ip -4 a

<!-- AUTO:SHOT:p2-interface-ws1 -->

2. Проверен файл, в котором установлен адрес 192.168.100.10/16.

**Файл Netplan ws1**

        sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p2-netplan-ws1 -->

3. Конфигурация применена и адрес проверен.

**Применение Netplan на ws1**

        sudo netplan apply

<!-- AUTO:SHOT:p2-apply-ws1 -->

**Адрес ws1 после Netplan**

        ip -4 a

<!-- AUTO:SHOT:p2-address-ws1 -->

#### ws2

1. Определён внутренний интерфейс.

**Интерфейсы ws2**

        ip -4 a

<!-- AUTO:SHOT:p2-interface-ws2 -->

2. Проверен файл, в котором установлен адрес 172.24.116.8/12.

**Файл Netplan ws2**

        sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p2-netplan-ws2 -->

3. Конфигурация применена, затем адрес проверен отдельно.

**Применение Netplan на ws2**

        sudo netplan apply

<!-- AUTO:SHOT:p2-apply-ws2 -->

**Адрес ws2 после Netplan**

        ip -4 a

<!-- AUTO:SHOT:p2-address-ws2 -->

### 2.2. Временные статические маршруты

Машины подключены одним внутренним сегментом, но их адреса находятся в разных IP-подсетях. Поэтому на каждой машине добавлен маршрут до сети второй машины через внутренний интерфейс.

На ws1:

**Добавление временного маршрута на ws1**

    sudo ip route add 172.16.0.0/12 dev __WS1_LAB_IF__

<!-- AUTO:SHOT:p2-manual-route-ws1 -->

**Таблица временных маршрутов ws1**

    ip r

<!-- AUTO:SHOT:p2-manual-table-ws1 -->

На ws2:

**Добавление временного маршрута на ws2**

    sudo ip route add 192.168.0.0/16 dev __WS2_LAB_IF__

<!-- AUTO:SHOT:p2-manual-route-ws2 -->

**Таблица временных маршрутов ws2**

    ip r

<!-- AUTO:SHOT:p2-manual-table-ws2 -->

Проверка связности выполнена в обе стороны.

**Ping ws1 до ws2 по временному маршруту**

    ping -c 3 172.24.116.8

<!-- AUTO:SHOT:p2-manual-ping-ws1 -->

**Ping ws2 до ws1 по временному маршруту**

    ping -c 3 192.168.100.10

<!-- AUTO:SHOT:p2-manual-ping-ws2 -->

### 2.3. Постоянные маршруты

Чтобы маршруты сохранились после перезагрузки, они добавлены в блок routes каждого файла Netplan. Для маршрута без next hop используется область link: сеть назначения подключена к тому же внутреннему L2-сегменту.

**Постоянный маршрут в Netplan ws1**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p2-persistent-netplan-ws1 -->

**Постоянный маршрут в Netplan ws2**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p2-persistent-netplan-ws2 -->

Файлы применены на каждой машине отдельно. Затем проверены таблицы маршрутизации и ping.

**Применение постоянного маршрута на ws1**

    sudo netplan apply

<!-- AUTO:SHOT:p2-persistent-apply-ws1 -->

**Постоянный маршрут в таблице ws1**

    ip r

<!-- AUTO:SHOT:p2-persistent-table-ws1 -->

**Применение постоянного маршрута на ws2**

    sudo netplan apply

<!-- AUTO:SHOT:p2-persistent-apply-ws2 -->

**Постоянный маршрут в таблице ws2**

    ip r

<!-- AUTO:SHOT:p2-persistent-table-ws2 -->

**Ping ws1 после сохранения маршрута**

    ping -c 3 172.24.116.8

<!-- AUTO:SHOT:p2-persistent-ping -->

## Часть 3. Измерение скорости через iperf3

### 3.1. Перевод единиц

- 8 Mbit/s = 1 MB/s;
- 100 MB/s = 800000 Kbit/s;
- 1 Gbit/s = 1000 Mbit/s.

### 3.2. Измерение скорости

iperf3 работает по схеме «сервер и клиент». Сервер запущен на ws1, клиент ws2 подключается к 192.168.100.10.

**Запуск сервера iperf3 на ws1**

    iperf3 -s -D

<!-- AUTO:SHOT:p3-server-start -->

**Измерение скорости на ws2**

    iperf3 -c 192.168.100.10

<!-- AUTO:SHOT:p3-client -->

Строки sender и receiver в последнем выводе содержат измеренную пропускную способность.

## Часть 4. Firewall, iptables и nmap

### 4.1. Правила iptables

На обеих машинах создан /etc/firewall.sh. Скрипты очищают прежние правила, разрешают TCP-порты 22 и 80 и задают правила echo-reply.

На ws1 DROP для исходящего echo-reply расположен раньше ACCEPT, поэтому первое терминальное совпадение блокирует ответ. На ws2 порядок обратный, поэтому echo-reply разрешается. iptables проверяет правила сверху вниз и останавливается на первом подходящем терминальном правиле.

#### ws1

**Файл firewall.sh на ws1**

    sudo cat /etc/firewall.sh

<!-- AUTO:SHOT:p4-script-ws1 -->

**Выдача права на запуск firewall.sh ws1**

    sudo chmod +x /etc/firewall.sh

<!-- AUTO:SHOT:p4-chmod-ws1 -->

**Запуск firewall.sh ws1**

    sudo /etc/firewall.sh

<!-- AUTO:SHOT:p4-run-ws1 -->

**Таблица iptables ws1**

    sudo iptables -L -n -v --line-numbers

<!-- AUTO:SHOT:p4-rules-ws1 -->

#### ws2

**Файл firewall.sh на ws2**

    sudo cat /etc/firewall.sh

<!-- AUTO:SHOT:p4-script-ws2 -->

**Выдача права на запуск firewall.sh ws2**

    sudo chmod +x /etc/firewall.sh

<!-- AUTO:SHOT:p4-chmod-ws2 -->

**Запуск firewall.sh ws2**

    sudo /etc/firewall.sh

<!-- AUTO:SHOT:p4-run-ws2 -->

**Таблица iptables ws2**

    sudo iptables -L -n -v --line-numbers

<!-- AUTO:SHOT:p4-rules-ws2 -->

### 4.2. Ping и nmap

ws1 не отвечает на ping из-за блокировки исходящего echo-reply, но это не означает, что VM выключена. Ключ -Pn отключает ICMP host discovery и позволяет nmap проверить host напрямую; в результате должна быть строка Host is up.

**Ping до ws1 при блокировке echo-reply**

    ping -c 3 -W 1 192.168.100.10

<!-- AUTO:SHOT:p4-ping -->

**Проверка ws1 через nmap**

    nmap -Pn 192.168.100.10

<!-- AUTO:SHOT:p4-nmap -->

## Часть 5. Статическая маршрутизация сети из пяти машин

В этой части настроена статическая маршрутизация между пятью машинами. Рабочая станция ws11 подключена к маршрутизатору r1. Маршрутизатор r1 соединён с r2, а к r2 подключены ws21 и ws22. Для участка между ws11 и r1 используется сеть 10.10.0.0/18. Соединение между r1 и r2 работает в сети 10.100.0.0/16. Машины ws21 и ws22 находятся в сети 10.20.0.0/26.

### 5.1. Адресация и применение Netplan

Сначала на каждой из пяти машин проверен файл конфигурации. Затем выполнены `netplan apply` и проверка IPv4-адреса.

#### Файлы Netplan

**Файл Netplan ws11**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p5-netplan-ws11 -->

**Файл Netplan r1**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p5-netplan-r1 -->

**Файл Netplan r2**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p5-netplan-r2 -->

**Файл Netplan ws21**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p5-netplan-ws21 -->

**Файл Netplan ws22**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p5-netplan-ws22 -->

#### Применение конфигурации

**Применение Netplan ws11**

    sudo netplan apply

<!-- AUTO:SHOT:p5-apply-ws11 -->

**Применение Netplan r1**

    sudo netplan apply

<!-- AUTO:SHOT:p5-apply-r1 -->

**Применение Netplan r2**

    sudo netplan apply

<!-- AUTO:SHOT:p5-apply-r2 -->

**Применение Netplan ws21**

    sudo netplan apply

<!-- AUTO:SHOT:p5-apply-ws21 -->

**Применение Netplan ws22**

    sudo netplan apply

<!-- AUTO:SHOT:p5-apply-ws22 -->

#### Контроль адресов

**IPv4-адрес ws11**

    ip -4 a

<!-- AUTO:SHOT:p5-address-ws11 -->

**IPv4-адреса r1**

    ip -4 a

<!-- AUTO:SHOT:p5-address-r1 -->

**IPv4-адреса r2**

    ip -4 a

<!-- AUTO:SHOT:p5-address-r2 -->

**IPv4-адрес ws21**

    ip -4 a

<!-- AUTO:SHOT:p5-address-ws21 -->

**IPv4-адрес ws22**

    ip -4 a

<!-- AUTO:SHOT:p5-address-ws22 -->

Проверена связь между ws21 и ws22, а также связь ws11 с ближайшим маршрутизатором r1.

**Ping ws21 до ws22**

    ping -c 3 10.20.0.10

<!-- AUTO:SHOT:p5-local-ping -->

**Ping ws11 до r1**

    ping -c 3 10.10.0.1

<!-- AUTO:SHOT:p5-r1-ping -->

### 5.2. Включение пересылки IPv4

Команда sysctl -w меняет параметр ядра сразу. Чтобы настройка сохранилась после перезагрузки, строка net.ipv4.ip_forward = 1 записана в /etc/sysctl.conf на r1 и r2.

**Временное включение пересылки IPv4 на r1**

    sudo sysctl -w net.ipv4.ip_forward=1

<!-- AUTO:SHOT:p5-forward-r1 -->

**Сохранение пересылки IPv4 в sysctl.conf на r1**

    sudo sysctl -p

<!-- AUTO:SHOT:p5-forward-r1-persistent -->

**Временное включение пересылки IPv4 на r2**

    sudo sysctl -w net.ipv4.ip_forward=1

<!-- AUTO:SHOT:p5-forward-r2 -->

**Сохранение пересылки IPv4 в sysctl.conf на r2**

    sudo sysctl -p

<!-- AUTO:SHOT:p5-forward-r2-persistent -->

### 5.3. Маршруты по умолчанию

Для локальной сети выбирается непосредственно подключённый маршрут. В иные сети рабочая станция отправляет пакет через default route: 10.10.0.1 у ws11 и 10.20.0.1 у ws21/ws22.

**Маршрут по умолчанию ws11**

    ip r

<!-- AUTO:SHOT:p5-default-route-ws11 -->

**Маршрут по умолчанию ws21**

    ip r

<!-- AUTO:SHOT:p5-default-route-ws21 -->

**Маршрут по умолчанию ws22**

    ip r

<!-- AUTO:SHOT:p5-default-route-ws22 -->

До добавления статических маршрутов на r2 запущен короткий захват ICMP, а с ws11 отправлен ping до r2. Ограничения `timeout` и `-c` нужны только для завершения tcpdump после полученного пакета.

**Перехват ping на r2**

    sudo timeout 15 tcpdump -tn -i eth1 -c 1 icmp

<!-- AUTO:SHOT:p5-tcpdump-r2 -->

**Ping ws11 до r2**

    ping -c 1 -W 1 10.100.0.12

<!-- AUTO:SHOT:p5-r2-ping -->

### 5.4. Статические маршруты на r1 и r2

В Netplan r1 задан маршрут 10.20.0.0/26 через 10.100.0.12; в Netplan r2 — маршрут 10.10.0.0/18 через 10.100.0.11. Маршруты проверены на каждом маршрутизаторе.

**Таблица маршрутов r1**

    ip r

<!-- AUTO:SHOT:p5-router-routes-r1 -->

**Таблица маршрутов r2**

    ip r

<!-- AUTO:SHOT:p5-router-routes-r2 -->

На ws11 сравниваются локальный маршрут и default route. Маршрут 10.10.0.0/18 точнее, поэтому выбран для своей сети; 0.0.0.0/0 служит запасным маршрутом для остальных адресов.

**Поиск локального маршрута ws11**

    ip r list 10.10.0.0/18

<!-- AUTO:SHOT:p5-route-local-ws11 -->

**Поиск default route ws11**

    ip r list 0.0.0.0/0

<!-- AUTO:SHOT:p5-route-default-ws11 -->

### 5.5. Построение списка маршрутизаторов

traceroute последовательно увеличивает TTL. Когда TTL обнуляется на очередном маршрутизаторе, тот возвращает ICMP Time Exceeded. По этим ответам виден путь от r1 через r2 к ws21.

На r1 перехвачен трафик traceroute, отправленного с ws11.

**Перехват traceroute на r1**

    sudo timeout 15 tcpdump -tnv -i __R1_LAB2_IF__ -c 2

<!-- AUTO:SHOT:p5-tcpdump-traceroute -->

**Маршрут от ws11 до ws21**

    traceroute -n 10.20.0.2

<!-- AUTO:SHOT:p5-traceroute -->

### 5.6. ICMP при маршрутизации

С ws11 отправлен один ping к несуществующему 10.30.0.111. tcpdump на r1 фиксирует проходящий ICMP-пакет, а ping показывает сообщение клиента.

**Перехват ICMP до несуществующего адреса на r1**

    sudo timeout 15 tcpdump -tn -i __R1_LAB1_IF__ -c 1 icmp

<!-- AUTO:SHOT:p5-tcpdump-icmp -->

**Ping ws11 до несуществующего адреса**

    ping -c 1 -W 1 10.30.0.111

<!-- AUTO:SHOT:p5-icmp -->

## Часть 6. DHCP

### 6.1. DHCP на r2

В dhcpd.conf на r2 для сети 10.20.0.0/26 заданы диапазон выдачи, шлюз и DNS. В resolv.conf указан DNS-сервер. Проверены файл, интерфейс службы и её состояние.

**Конфигурация DHCP r2**

    sudo cat /etc/dhcp/dhcpd.conf

<!-- AUTO:SHOT:p6-dhcp-r2 -->

**DNS в resolv.conf r2**

    sudo cat /etc/resolv.conf

<!-- AUTO:SHOT:p6-resolv-r2 -->

**Интерфейс DHCP-сервера r2**

    sudo cat /etc/default/isc-dhcp-server

<!-- AUTO:SHOT:p6-default-r2 -->

**Перезапуск DHCP-сервера r2**

    sudo systemctl restart isc-dhcp-server

<!-- AUTO:SHOT:p6-dhcp-r2-restart -->

**Статус DHCP-сервера r2**

    systemctl is-active isc-dhcp-server

<!-- AUTO:SHOT:p6-dhcp-r2-status -->

На ws21 и ws22 включён dhcp4. После перезапуска DHCP-сервера на обеих машинах обновлена аренда. Затем проверены адреса, маршрут и ping до ws22.

**DHCP в Netplan ws21**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p6-netplan-ws21 -->

**Настройка DHCP в Netplan ws22**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p6-netplan-ws22 -->

**Освобождение аренды DHCP на ws22**

    sudo dhclient -r __WS22_LAB_IF__

<!-- AUTO:SHOT:p6-release-ws22 -->

**Запрос новой аренды DHCP на ws22**

    sudo dhclient -v __WS22_LAB_IF__

<!-- AUTO:SHOT:p6-renew-ws22 -->

**Адрес ws22 после обновления DHCP**

    ip -4 a

<!-- AUTO:SHOT:p6-address-ws22 -->

**Маршрут от DHCP на ws22**

    ip r

<!-- AUTO:SHOT:p6-route-ws22 -->

**Освобождение аренды DHCP на ws21**

    sudo dhclient -r __WS21_LAB_IF__

<!-- AUTO:SHOT:p6-release-ws21 -->

**Запрос новой аренды DHCP на ws21**

    sudo dhclient -v __WS21_LAB_IF__

<!-- AUTO:SHOT:p6-renew-ws21 -->

**Адрес ws21 после обновления DHCP**

    ip -4 a

<!-- AUTO:SHOT:p6-address-ws21-after -->

**Маршрут от DHCP на ws21**

    ip r

<!-- AUTO:SHOT:p6-route-ws21 -->

**Ping ws21 до ws22 после DHCP**

    ping -c 3 10.20.0.10

<!-- AUTO:SHOT:p6-ping-ws21-ws22 -->

### 6.2. Привязка аренды ws11 к MAC

В Netplan ws11 установлен MAC 10:10:10:10:10:ba и включён dhcp4. На r1 блок host ws11 связывает этот MAC с fixed-address 10.10.0.2. Поэтому ws11 получает закреплённый адрес, а не произвольный адрес из range.

**MAC и DHCP в Netplan ws11**

    sudo cat /etc/netplan/00-installer-config.yaml

<!-- AUTO:SHOT:p6-netplan-ws11 -->

**Резервирование DHCP по MAC на r1**

    sudo cat /etc/dhcp/dhcpd.conf

<!-- AUTO:SHOT:p6-dhcp-r1 -->

**DNS в resolv.conf r1**

    sudo cat /etc/resolv.conf

<!-- AUTO:SHOT:p6-resolv-r1 -->

**Перезапуск DHCP-сервера r1**

    sudo systemctl restart isc-dhcp-server

<!-- AUTO:SHOT:p6-dhcp-r1-restart -->

**Статус DHCP-сервера r1**

    systemctl is-active isc-dhcp-server

<!-- AUTO:SHOT:p6-dhcp-r1-status -->

**Адрес ws11 от привязанной DHCP-аренды**

    ip -4 a

<!-- AUTO:SHOT:p6-address-ws11 -->

В конфигурации использованы DHCP-опции subnet и netmask для описания сети, range для задания пула адресов, option routers для шлюза, option domain-name-servers для DNS и host/hardware ethernet/fixed-address для резервирования адреса по MAC.

## Часть 7. NAT, SNAT и DNAT

### 7.1. Apache на ws22 и r1

На ws22 и r1 в ports.conf установлено Listen 0.0.0.0:80. Проверены файл, служба и HTTP-ответ.

#### ws22

**Настройка Apache ws22**

    sudo cat /etc/apache2/ports.conf

<!-- AUTO:SHOT:p7-apache-ws22-config -->

**Запуск Apache ws22**

    sudo service apache2 start

<!-- AUTO:SHOT:p7-apache-ws22-start -->

**Статус Apache ws22**

    sudo service apache2 status

<!-- AUTO:SHOT:p7-apache-ws22-status -->

**HTTP-проверка Apache ws22**

    curl -sSI http://127.0.0.1/

<!-- AUTO:SHOT:p7-apache-ws22-http -->

#### r1

**Настройка Apache r1**

    sudo cat /etc/apache2/ports.conf

<!-- AUTO:SHOT:p7-apache-r1-config -->

**Запуск Apache r1**

    sudo service apache2 start

<!-- AUTO:SHOT:p7-apache-r1-start -->

**Статус Apache r1**

    sudo service apache2 status

<!-- AUTO:SHOT:p7-apache-r1-status -->

**HTTP-проверка Apache r1**

    curl -sSI http://127.0.0.1/

<!-- AUTO:SHOT:p7-apache-r1-http -->

### 7.2. FORWARD DROP и разрешение ICMP

Сначала firewall r2 очищает filter/NAT и устанавливает policy FORWARD DROP. Поэтому r1 не может отправить ICMP через r2 к ws22. Затем в скрипт добавлено правило разрешения всех ICMP-пакетов, и ping повторён.

**Скрипт firewall с FORWARD DROP**

    sudo cat /etc/firewall.sh

<!-- AUTO:SHOT:p7-drop-script -->

**Выдача права на запуск firewall r2**

    sudo chmod +x /etc/firewall.sh

<!-- AUTO:SHOT:p7-drop-chmod -->

**Запуск firewall с FORWARD DROP**

    sudo /etc/firewall.sh

<!-- AUTO:SHOT:p7-drop-run -->

**Таблица FORWARD с политикой DROP**

    sudo iptables -L FORWARD -n -v --line-numbers

<!-- AUTO:SHOT:p7-drop-rules -->

**Ping заблокирован политикой FORWARD**

    ping -c 3 -W 1 10.20.0.10

<!-- AUTO:SHOT:p7-ping-blocked -->

**Скрипт firewall с разрешением ICMP**

    sudo cat /etc/firewall.sh

<!-- AUTO:SHOT:p7-icmp-script -->

**Применение правила разрешения ICMP**

    sudo /etc/firewall.sh

<!-- AUTO:SHOT:p7-icmp-run -->

**Таблица FORWARD после разрешения ICMP**

    sudo iptables -L FORWARD -n -v --line-numbers

<!-- AUTO:SHOT:p7-icmp-rules -->

**Ping после разрешения ICMP**

    ping -c 3 10.20.0.10

<!-- AUTO:SHOT:p7-ping-allowed -->

### 7.3. SNAT и DNAT

На r2 добавлены MASQUERADE в POSTROUTING для исходящего трафика 10.20.0.0/26 и DNAT в PREROUTING с 10.100.0.12:8080 на 10.20.0.10:80. В FORWARD добавлены правила для разрешения соответствующих TCP-пакетов и ответов.

**Скрипт firewall с SNAT и DNAT**

    sudo cat /etc/firewall.sh

<!-- AUTO:SHOT:p7-nat-script -->

**Применение правил SNAT и DNAT**

    sudo /etc/firewall.sh

<!-- AUTO:SHOT:p7-nat-run -->

**Правила цепочки FORWARD на r2**

    sudo iptables -L FORWARD -n -v --line-numbers

<!-- AUTO:SHOT:p7-nat-filter -->

**Таблица NAT r2**

    sudo iptables -t nat -L -n -v --line-numbers

<!-- AUTO:SHOT:p7-nat-table -->

Проверка SNAT выполняется с ws22 до Apache на r1. Проверка DNAT выполняется с r1 на r2:8080; успешный HTTP-ответ выдаёт Apache ws22.

**Проверка SNAT с ws22 до r1**

    curl -sSI http://10.100.0.11/

<!-- AUTO:SHOT:p7-snat -->

**Проверка DNAT через r2:8080**

    curl -sSI http://10.100.0.12:8080/

<!-- AUTO:SHOT:p7-dnat -->

## Часть 8. SSH-туннели

На ws22 Apache переведён на Listen 127.0.0.1:80. Следовательно, web-сервер напрямую слушает только loopback-интерфейс; дальнейшая доступность достигается SSH-переадресацией.

**Apache ws22 слушает localhost**

    sudo cat /etc/apache2/ports.conf

<!-- AUTO:SHOT:p8-localhost-config -->

**Проверка адреса прослушивания Apache**

    sudo ss -ltnp | grep ':80'

<!-- AUTO:SHOT:p8-localhost-listener -->

### 8.1. Локальная переадресация портов

На ws21 запущен локальный SSH-туннель командой `ssh -N -L 8080:127.0.0.1:80 user@10.20.0.10`. Локальный порт 8080 направлен к Apache на ws22. Затем проверены процесс, порт и HTTP-запрос к локальному адресу.

**Процесс локального SSH-туннеля**

    pgrep ssh

<!-- AUTO:SHOT:p8-local-process -->

**Порт туннеля на ws21**

    ss -ltnp | grep ':8080'

<!-- AUTO:SHOT:p8-local-listener -->

**Проверка локального SSH-туннеля**

    curl -sSI http://127.0.0.1:8080/

<!-- AUTO:SHOT:p8-local -->

### 8.2. Обратная переадресация портов

Для обратной переадресации на ws22 открыт SSH-туннель командой `ssh -N -R 127.0.0.1:8080:127.0.0.1:80 user@10.10.0.2`. Порт 8080 слушается на ws11 и пересылает запросы к Apache на ws22. Затем проверены процесс, порт и HTTP-результат.

**Процесс обратного SSH-туннеля**

    pgrep ssh

<!-- AUTO:SHOT:p8-remote-process -->

**Порт обратного туннеля на ws11**

    ss -ltnp | grep ':8080'

<!-- AUTO:SHOT:p8-remote-listener -->

**Проверка обратного SSH-туннеля**

    curl -sSI http://127.0.0.1:8080/

<!-- AUTO:SHOT:p8-remote -->
