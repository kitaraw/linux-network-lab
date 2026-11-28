# Сети в Linux

Работа выполнена на Ubuntu 24.04 LTS. В первых четырёх частях использованы машины ws1 и ws2. В частях 5–8 использованы ws11, r1, r2, ws21 и ws22.

Машине ws1 назначен адрес 192.168.100.10/16, а машине ws2 — адрес 172.24.116.8/12. На ws11 настроен адрес 10.10.0.2/18. Маршрутизатор r1 использует адреса 10.10.0.1/18 и 10.100.0.11/16. На r2 настроены адреса 10.100.0.12/16 и 10.20.0.1/26. Машина ws21 получила адрес 10.20.0.2/26, а ws22 — 10.20.0.10/26.

В первой сети работают ws1 и ws2. В расширенной сети ws11 подключена к r1, r1 соединён с r2, а к r2 подключены ws21 и ws22.

## Часть 1. IP-адресация и ipcalc

### 1.1. Сети и маски

Для адреса 192.167.38.54/13 маска равна 255.248.0.0. Размер блока в третьем октете: 256 − 248 = 8; число 38 попадает в блок 32–39. Следовательно, адрес сети — 192.160.0.0/13, первый хост — 192.160.0.1, последний хост — 192.167.255.254, broadcast — 192.167.255.255.

**Расчёт сети 192.167.38.54/13**

    ipcalc 192.167.38.54/13

![Расчёт сети 192.167.38.54/13](images/part1/01-p1-network.png)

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

![Loopback 127.0.0.1](images/part1/02-p1-localhost-127-0-0-1.png)

**Loopback 127.0.0.2**

    ping -c 3 127.0.0.2

![Loopback 127.0.0.2](images/part1/03-p1-localhost-127-0-0-2.png)

**Loopback 127.1.0.1**

    ping -c 3 127.1.0.1

![Loopback 127.1.0.1](images/part1/04-p1-localhost-127-1-0-1.png)

### 1.3. Диапазоны и сегменты сети

Частные диапазоны IPv4: 10.0.0.0/8, 172.16.0.0/12 и 192.168.0.0/16.

Частные адреса: 10.0.0.45, 192.168.4.2, 172.20.250.4, 172.16.255.255, 10.10.10.10.

Публичные адреса: 134.43.0.2, 172.0.2.1, 192.172.0.1, 172.68.0.2, 192.169.168.1.

Для 10.10.0.0/18 диапазон хостов — 10.10.0.1–10.10.63.254. Из данных адресов шлюза подходят 10.10.0.2, 10.10.10.10 и 10.10.1.255. Адреса 10.0.0.1 и 10.10.100.1 не входят в сеть.

**Диапазон сети 10.10.0.0/18**

    ipcalc 10.10.0.0/18

![Диапазон сети 10.10.0.0/18](images/part1/05-p1-gateway.png)

## Часть 2. Статическая маршрутизация между двумя машинами

### 2.1. Интерфейсы, Netplan и адреса

Для ws1 и ws2 в Netplan заданы адреса лабораторных интерфейсов и маршруты из задания.

#### ws1

1. Определён внутренний интерфейс.

**Интерфейсы ws1**

        ip -4 a

![Интерфейсы ws1](images/part2/01-p2-interface-ws1.png)

2. Проверен файл, в котором установлен адрес 192.168.100.10/16.

**Файл Netplan ws1**

        sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan ws1](images/part2/02-p2-netplan-ws1.png)

3. Конфигурация применена и адрес проверен.

**Применение Netplan на ws1**

        sudo netplan apply

![Применение Netplan на ws1](images/part2/03-p2-apply-ws1.png)

**Адрес ws1 после Netplan**

        ip -4 a

![Адрес ws1 после Netplan](images/part2/04-p2-address-ws1.png)

#### ws2

1. Определён внутренний интерфейс.

**Интерфейсы ws2**

        ip -4 a

![Интерфейсы ws2](images/part2/05-p2-interface-ws2.png)

2. Проверен файл, в котором установлен адрес 172.24.116.8/12.

**Файл Netplan ws2**

        sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan ws2](images/part2/06-p2-netplan-ws2.png)

3. Конфигурация применена, затем адрес проверен отдельно.

**Применение Netplan на ws2**

        sudo netplan apply

![Применение Netplan на ws2](images/part2/07-p2-apply-ws2.png)

**Адрес ws2 после Netplan**

        ip -4 a

![Адрес ws2 после Netplan](images/part2/08-p2-address-ws2.png)

### 2.2. Временные статические маршруты

Машины подключены одним внутренним сегментом, но их адреса находятся в разных IP-подсетях. Поэтому на каждой машине добавлен маршрут до сети второй машины через внутренний интерфейс.

На ws1:

**Добавление временного маршрута на ws1**

    sudo ip route add 172.16.0.0/12 dev eth1

![Добавление временного маршрута на ws1](images/part2/09-p2-manual-route-ws1.png)

**Таблица временных маршрутов ws1**

    ip r

![Таблица временных маршрутов ws1](images/part2/10-p2-manual-table-ws1.png)

На ws2:

**Добавление временного маршрута на ws2**

    sudo ip route add 192.168.0.0/16 dev eth1

![Добавление временного маршрута на ws2](images/part2/11-p2-manual-route-ws2.png)

**Таблица временных маршрутов ws2**

    ip r

![Таблица временных маршрутов ws2](images/part2/12-p2-manual-table-ws2.png)

Проверка связности выполнена в обе стороны.

**Ping ws1 до ws2 по временному маршруту**

    ping -c 3 172.24.116.8

![Ping ws1 до ws2 по временному маршруту](images/part2/13-p2-manual-ping-ws1.png)

**Ping ws2 до ws1 по временному маршруту**

    ping -c 3 192.168.100.10

![Ping ws2 до ws1 по временному маршруту](images/part2/14-p2-manual-ping-ws2.png)

### 2.3. Постоянные маршруты

Чтобы маршруты сохранились после перезагрузки, они добавлены в блок routes каждого файла Netplan. Для маршрута без next hop используется область link: сеть назначения подключена к тому же внутреннему L2-сегменту.

**Постоянный маршрут в Netplan ws1**

    sudo cat /etc/netplan/00-installer-config.yaml

![Постоянный маршрут в Netplan ws1](images/part2/15-p2-persistent-netplan-ws1.png)

**Постоянный маршрут в Netplan ws2**

    sudo cat /etc/netplan/00-installer-config.yaml

![Постоянный маршрут в Netplan ws2](images/part2/16-p2-persistent-netplan-ws2.png)

Файлы применены на каждой машине отдельно. Затем проверены таблицы маршрутизации и ping.

**Применение постоянного маршрута на ws1**

    sudo netplan apply

![Применение постоянного маршрута на ws1](images/part2/17-p2-persistent-apply-ws1.png)

**Постоянный маршрут в таблице ws1**

    ip r

![Постоянный маршрут в таблице ws1](images/part2/18-p2-persistent-table-ws1.png)

**Применение постоянного маршрута на ws2**

    sudo netplan apply

![Применение постоянного маршрута на ws2](images/part2/19-p2-persistent-apply-ws2.png)

**Постоянный маршрут в таблице ws2**

    ip r

![Постоянный маршрут в таблице ws2](images/part2/20-p2-persistent-table-ws2.png)

**Ping ws1 после сохранения маршрута**

    ping -c 3 172.24.116.8

![Ping ws1 после сохранения маршрута](images/part2/21-p2-persistent-ping.png)

## Часть 3. Измерение скорости через iperf3

### 3.1. Перевод единиц

- 8 Mbit/s = 1 MB/s;
- 100 MB/s = 800000 Kbit/s;
- 1 Gbit/s = 1000 Mbit/s.

### 3.2. Измерение скорости

iperf3 работает по схеме «сервер и клиент». Сервер запущен на ws1, клиент ws2 подключается к 192.168.100.10.

**Запуск сервера iperf3 на ws1**

    iperf3 -s -D

![Запуск сервера iperf3 на ws1](images/part3/01-p3-server-start.png)

**Измерение скорости на ws2**

    iperf3 -c 192.168.100.10

![Измерение скорости на ws2](images/part3/02-p3-client.png)

Строки sender и receiver в последнем выводе содержат измеренную пропускную способность.

## Часть 4. Firewall, iptables и nmap

### 4.1. Правила iptables

На обеих машинах создан /etc/firewall.sh. Скрипты очищают прежние правила, разрешают TCP-порты 22 и 80 и задают правила echo-reply.

На ws1 DROP для исходящего echo-reply расположен раньше ACCEPT, поэтому первое терминальное совпадение блокирует ответ. На ws2 порядок обратный, поэтому echo-reply разрешается. iptables проверяет правила сверху вниз и останавливается на первом подходящем терминальном правиле.

#### ws1

**Файл firewall.sh на ws1**

    sudo cat /etc/firewall.sh

![Файл firewall.sh на ws1](images/part4/01-p4-script-ws1.png)

**Выдача права на запуск firewall.sh ws1**

    sudo chmod +x /etc/firewall.sh

![Выдача права на запуск firewall.sh ws1](images/part4/02-p4-chmod-ws1.png)

**Запуск firewall.sh ws1**

    sudo /etc/firewall.sh

![Запуск firewall.sh ws1](images/part4/03-p4-run-ws1.png)

**Таблица iptables ws1**

    sudo iptables -L -n -v --line-numbers

![Таблица iptables ws1](images/part4/04-p4-rules-ws1.png)

#### ws2

**Файл firewall.sh на ws2**

    sudo cat /etc/firewall.sh

![Файл firewall.sh на ws2](images/part4/05-p4-script-ws2.png)

**Выдача права на запуск firewall.sh ws2**

    sudo chmod +x /etc/firewall.sh

![Выдача права на запуск firewall.sh ws2](images/part4/06-p4-chmod-ws2.png)

**Запуск firewall.sh ws2**

    sudo /etc/firewall.sh

![Запуск firewall.sh ws2](images/part4/07-p4-run-ws2.png)

**Таблица iptables ws2**

    sudo iptables -L -n -v --line-numbers

![Таблица iptables ws2](images/part4/08-p4-rules-ws2.png)

### 4.2. Ping и nmap

ws1 не отвечает на ping из-за блокировки исходящего echo-reply, но это не означает, что VM выключена. Ключ -Pn отключает ICMP host discovery и позволяет nmap проверить host напрямую; в результате должна быть строка Host is up.

**Ping до ws1 при блокировке echo-reply**

    ping -c 3 -W 1 192.168.100.10

![Ping до ws1 при блокировке echo-reply](images/part4/09-p4-ping.png)

**Проверка ws1 через nmap**

    nmap -Pn 192.168.100.10

![Проверка ws1 через nmap](images/part4/10-p4-nmap.png)

## Часть 5. Статическая маршрутизация сети из пяти машин

В этой части настроена статическая маршрутизация между пятью машинами. Рабочая станция ws11 подключена к маршрутизатору r1. Маршрутизатор r1 соединён с r2, а к r2 подключены ws21 и ws22. Для участка между ws11 и r1 используется сеть 10.10.0.0/18. Соединение между r1 и r2 работает в сети 10.100.0.0/16. Машины ws21 и ws22 находятся в сети 10.20.0.0/26.

### 5.1. Адресация и применение Netplan

Сначала на каждой из пяти машин проверен файл конфигурации. Затем выполнены `netplan apply` и проверка IPv4-адреса.

#### Файлы Netplan

**Файл Netplan ws11**

    sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan ws11](images/part5/01-p5-netplan-ws11.png)

**Файл Netplan r1**

    sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan r1](images/part5/02-p5-netplan-r1.png)

**Файл Netplan r2**

    sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan r2](images/part5/03-p5-netplan-r2.png)

**Файл Netplan ws21**

    sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan ws21](images/part5/04-p5-netplan-ws21.png)

**Файл Netplan ws22**

    sudo cat /etc/netplan/00-installer-config.yaml

![Файл Netplan ws22](images/part5/05-p5-netplan-ws22.png)

#### Применение конфигурации

**Применение Netplan ws11**

    sudo netplan apply

![Применение Netplan ws11](images/part5/06-p5-apply-ws11.png)

**Применение Netplan r1**

    sudo netplan apply

![Применение Netplan r1](images/part5/07-p5-apply-r1.png)

**Применение Netplan r2**

    sudo netplan apply

![Применение Netplan r2](images/part5/08-p5-apply-r2.png)

**Применение Netplan ws21**

    sudo netplan apply

![Применение Netplan ws21](images/part5/09-p5-apply-ws21.png)

**Применение Netplan ws22**

    sudo netplan apply

![Применение Netplan ws22](images/part5/10-p5-apply-ws22.png)

#### Контроль адресов

**IPv4-адрес ws11**

    ip -4 a

![IPv4-адрес ws11](images/part5/11-p5-address-ws11.png)

**IPv4-адреса r1**

    ip -4 a

![IPv4-адреса r1](images/part5/12-p5-address-r1.png)

**IPv4-адреса r2**

    ip -4 a

![IPv4-адреса r2](images/part5/13-p5-address-r2.png)

**IPv4-адрес ws21**

    ip -4 a

![IPv4-адрес ws21](images/part5/14-p5-address-ws21.png)

**IPv4-адрес ws22**

    ip -4 a

![IPv4-адрес ws22](images/part5/15-p5-address-ws22.png)

Проверена связь между ws21 и ws22, а также связь ws11 с ближайшим маршрутизатором r1.

**Ping ws21 до ws22**

    ping -c 3 10.20.0.10

![Ping ws21 до ws22](images/part5/16-p5-local-ping.png)

**Ping ws11 до r1**

    ping -c 3 10.10.0.1

![Ping ws11 до r1](images/part5/17-p5-r1-ping.png)

### 5.2. Включение пересылки IPv4

Команда sysctl -w меняет параметр ядра сразу. Чтобы настройка сохранилась после перезагрузки, строка net.ipv4.ip_forward = 1 записана в /etc/sysctl.conf на r1 и r2.

**Временное включение пересылки IPv4 на r1**

    sudo sysctl -w net.ipv4.ip_forward=1

![Временное включение пересылки IPv4 на r1](images/part5/18-p5-forward-r1.png)

**Сохранение пересылки IPv4 в sysctl.conf на r1**

    sudo sysctl -p

![Сохранение пересылки IPv4 в sysctl.conf на r1](images/part5/19-p5-forward-r1-persistent.png)

**Временное включение пересылки IPv4 на r2**

    sudo sysctl -w net.ipv4.ip_forward=1

![Временное включение пересылки IPv4 на r2](images/part5/20-p5-forward-r2.png)

**Сохранение пересылки IPv4 в sysctl.conf на r2**

    sudo sysctl -p

![Сохранение пересылки IPv4 в sysctl.conf на r2](images/part5/21-p5-forward-r2-persistent.png)

### 5.3. Маршруты по умолчанию

Для локальной сети выбирается непосредственно подключённый маршрут. В иные сети рабочая станция отправляет пакет через default route: 10.10.0.1 у ws11 и 10.20.0.1 у ws21/ws22.

**Маршрут по умолчанию ws11**

    ip r

![Маршрут по умолчанию ws11](images/part5/22-p5-default-route-ws11.png)

**Маршрут по умолчанию ws21**

    ip r

![Маршрут по умолчанию ws21](images/part5/23-p5-default-route-ws21.png)

**Маршрут по умолчанию ws22**

    ip r

![Маршрут по умолчанию ws22](images/part5/24-p5-default-route-ws22.png)

До добавления статических маршрутов на r2 запущен короткий захват ICMP, а с ws11 отправлен ping до r2. Ограничения `timeout` и `-c` нужны только для завершения tcpdump после полученного пакета.

**Перехват ping на r2**

    sudo timeout 15 tcpdump -tn -i eth1 -c 1 icmp

![Перехват ping на r2](images/part5/25-p5-tcpdump-r2.png)

**Ping ws11 до r2**

    ping -c 1 -W 1 10.100.0.12

![Ping ws11 до r2](images/part5/26-p5-r2-ping.png)

### 5.4. Статические маршруты на r1 и r2

В Netplan r1 задан маршрут 10.20.0.0/26 через 10.100.0.12; в Netplan r2 — маршрут 10.10.0.0/18 через 10.100.0.11. Маршруты проверены на каждом маршрутизаторе.

**Таблица маршрутов r1**

    ip r

![Таблица маршрутов r1](images/part5/27-p5-router-routes-r1.png)

**Таблица маршрутов r2**

    ip r

![Таблица маршрутов r2](images/part5/28-p5-router-routes-r2.png)

На ws11 сравниваются локальный маршрут и default route. Маршрут 10.10.0.0/18 точнее, поэтому выбран для своей сети; 0.0.0.0/0 служит запасным маршрутом для остальных адресов.

**Поиск локального маршрута ws11**

    ip r list 10.10.0.0/18

![Поиск локального маршрута ws11](images/part5/29-p5-route-local-ws11.png)

**Поиск default route ws11**

    ip r list 0.0.0.0/0

![Поиск default route ws11](images/part5/30-p5-route-default-ws11.png)

### 5.5. Построение списка маршрутизаторов

traceroute последовательно увеличивает TTL. Когда TTL обнуляется на очередном маршрутизаторе, тот возвращает ICMP Time Exceeded. По этим ответам виден путь от r1 через r2 к ws21.

На r1 перехвачен трафик traceroute, отправленного с ws11.

**Перехват traceroute на r1**

    sudo timeout 15 tcpdump -tnv -i eth2 -c 2

![Перехват traceroute на r1](images/part5/31-p5-tcpdump-traceroute.png)

**Маршрут от ws11 до ws21**

    traceroute -n 10.20.0.2

![Маршрут от ws11 до ws21](images/part5/32-p5-traceroute.png)

### 5.6. ICMP при маршрутизации

С ws11 отправлен один ping к несуществующему 10.30.0.111. tcpdump на r1 фиксирует проходящий ICMP-пакет, а ping показывает сообщение клиента.

**Перехват ICMP до несуществующего адреса на r1**

    sudo timeout 15 tcpdump -tn -i eth1 -c 1 icmp

![Перехват ICMP до несуществующего адреса на r1](images/part5/33-p5-tcpdump-icmp.png)

**Ping ws11 до несуществующего адреса**

    ping -c 1 -W 1 10.30.0.111

![Ping ws11 до несуществующего адреса](images/part5/34-p5-icmp.png)

## Часть 6. DHCP

### 6.1. DHCP на r2

В dhcpd.conf на r2 для сети 10.20.0.0/26 заданы диапазон выдачи, шлюз и DNS. В resolv.conf указан DNS-сервер. Проверены файл, интерфейс службы и её состояние.

**Конфигурация DHCP r2**

    sudo cat /etc/dhcp/dhcpd.conf

![Конфигурация DHCP r2](images/part6/01-p6-dhcp-r2.png)

**DNS в resolv.conf r2**

    sudo cat /etc/resolv.conf

![DNS в resolv.conf r2](images/part6/02-p6-resolv-r2.png)

**Интерфейс DHCP-сервера r2**

    sudo cat /etc/default/isc-dhcp-server

![Интерфейс DHCP-сервера r2](images/part6/03-p6-default-r2.png)

**Перезапуск DHCP-сервера r2**

    sudo systemctl restart isc-dhcp-server

![Перезапуск DHCP-сервера r2](images/part6/04-p6-dhcp-r2-restart.png)

**Статус DHCP-сервера r2**

    systemctl is-active isc-dhcp-server

![Статус DHCP-сервера r2](images/part6/05-p6-dhcp-r2-status.png)

На ws21 и ws22 включён dhcp4. После перезапуска DHCP-сервера на обеих машинах обновлена аренда. Затем проверены адреса, маршрут и ping до ws22.

**DHCP в Netplan ws21**

    sudo cat /etc/netplan/00-installer-config.yaml

![DHCP в Netplan ws21](images/part6/06-p6-netplan-ws21.png)

**Настройка DHCP в Netplan ws22**

    sudo cat /etc/netplan/00-installer-config.yaml

![DHCP в Netplan ws22](images/part6/07-p6-netplan-ws22.png)

**Освобождение аренды DHCP на ws22**

    sudo dhclient -r __WS22_LAB_IF__

![Освобождение аренды DHCP на ws22](images/part6/08-p6-release-ws22.png)

**Запрос новой аренды DHCP на ws22**

    sudo dhclient -v __WS22_LAB_IF__

![Запрос новой аренды DHCP на ws22](images/part6/09-p6-renew-ws22.png)

**Адрес ws22 после обновления DHCP**

    ip -4 a

![Адрес ws22 после обновления DHCP](images/part6/10-p6-address-ws22.png)

**Маршрут от DHCP на ws22**

    ip r

![Маршрут от DHCP на ws22](images/part6/11-p6-route-ws22.png)

**Освобождение аренды DHCP на ws21**

    sudo dhclient -r eth1

![Освобождение аренды DHCP на ws21](images/part6/12-p6-release-ws21.png)

**Запрос новой аренды DHCP на ws21**

    sudo dhclient -v eth1

![Запрос новой аренды DHCP на ws21](images/part6/13-p6-renew-ws21.png)

**Адрес ws21 после обновления DHCP**

    ip -4 a

![Адрес ws21 после обновления DHCP](images/part6/14-p6-address-ws21-after.png)

**Маршрут от DHCP на ws21**

    ip r

![Маршрут от DHCP на ws21](images/part6/15-p6-route-ws21.png)

**Ping ws21 до ws22 после DHCP**

    ping -c 3 10.20.0.10

![Ping ws21 до ws22 после DHCP](images/part6/16-p6-ping-ws21-ws22.png)

### 6.2. Привязка аренды ws11 к MAC

В Netplan ws11 установлен MAC 10:10:10:10:10:ba и включён dhcp4. На r1 блок host ws11 связывает этот MAC с fixed-address 10.10.0.2. Поэтому ws11 получает закреплённый адрес, а не произвольный адрес из range.

**MAC и DHCP в Netplan ws11**

    sudo cat /etc/netplan/00-installer-config.yaml

![MAC и DHCP в Netplan ws11](images/part6/17-p6-netplan-ws11.png)

**Резервирование DHCP по MAC на r1**

    sudo cat /etc/dhcp/dhcpd.conf

![Резервирование DHCP по MAC на r1](images/part6/18-p6-dhcp-r1.png)

**DNS в resolv.conf r1**

    sudo cat /etc/resolv.conf

![DNS в resolv.conf r1](images/part6/19-p6-resolv-r1.png)

**Перезапуск DHCP-сервера r1**

    sudo systemctl restart isc-dhcp-server

![Перезапуск DHCP-сервера r1](images/part6/20-p6-dhcp-r1-restart.png)

**Статус DHCP-сервера r1**

    systemctl is-active isc-dhcp-server

![Статус DHCP-сервера r1](images/part6/21-p6-dhcp-r1-status.png)

**Адрес ws11 от привязанной DHCP-аренды**

    ip -4 a

![Адрес ws11 от привязанной DHCP-аренды](images/part6/22-p6-address-ws11.png)

В конфигурации использованы DHCP-опции subnet и netmask для описания сети, range для задания пула адресов, option routers для шлюза, option domain-name-servers для DNS и host/hardware ethernet/fixed-address для резервирования адреса по MAC.

## Часть 7. NAT, SNAT и DNAT

### 7.1. Apache на ws22 и r1

На ws22 и r1 в ports.conf установлено Listen 0.0.0.0:80. Проверены файл, служба и HTTP-ответ.

#### ws22

**Настройка Apache ws22**

    sudo cat /etc/apache2/ports.conf

![Настройка Apache ws22](images/part7/01-p7-apache-ws22-config.png)

**Запуск Apache ws22**

    sudo service apache2 start

![Запуск Apache ws22](images/part7/02-p7-apache-ws22-start.png)

**Статус Apache ws22**

    sudo service apache2 status

![Статус Apache ws22](images/part7/03-p7-apache-ws22-status.png)

**HTTP-проверка Apache ws22**

    curl -sSI http://127.0.0.1/

![HTTP-проверка Apache ws22](images/part7/04-p7-apache-ws22-http.png)

#### r1

**Настройка Apache r1**

    sudo cat /etc/apache2/ports.conf

![Настройка Apache r1](images/part7/05-p7-apache-r1-config.png)

**Запуск Apache r1**

    sudo service apache2 start

![Запуск Apache r1](images/part7/06-p7-apache-r1-start.png)

**Статус Apache r1**

    sudo service apache2 status

![Статус Apache r1](images/part7/07-p7-apache-r1-status.png)

**HTTP-проверка Apache r1**

    curl -sSI http://127.0.0.1/

![HTTP-проверка Apache r1](images/part7/08-p7-apache-r1-http.png)

### 7.2. FORWARD DROP и разрешение ICMP

Сначала firewall r2 очищает filter/NAT и устанавливает policy FORWARD DROP. Поэтому r1 не может отправить ICMP через r2 к ws22. Затем в скрипт добавлено правило разрешения всех ICMP-пакетов, и ping повторён.

**Скрипт firewall с FORWARD DROP**

    sudo cat /etc/firewall.sh

![Скрипт firewall с FORWARD DROP](images/part7/09-p7-drop-script.png)

**Выдача права на запуск firewall r2**

    sudo chmod +x /etc/firewall.sh

![Выдача права на запуск firewall r2](images/part7/10-p7-drop-chmod.png)

**Запуск firewall с FORWARD DROP**

    sudo /etc/firewall.sh

![Запуск firewall с FORWARD DROP](images/part7/11-p7-drop-run.png)

**Таблица FORWARD с политикой DROP**

    sudo iptables -L FORWARD -n -v --line-numbers

![Таблица FORWARD с политикой DROP](images/part7/12-p7-drop-rules.png)

**Ping заблокирован политикой FORWARD**

    ping -c 3 -W 1 10.20.0.10

![Ping заблокирован политикой FORWARD](images/part7/13-p7-ping-blocked.png)

**Скрипт firewall с разрешением ICMP**

    sudo cat /etc/firewall.sh

![Скрипт firewall с разрешением ICMP](images/part7/14-p7-icmp-script.png)

**Применение правила разрешения ICMP**

    sudo /etc/firewall.sh

![Применение правила разрешения ICMP](images/part7/15-p7-icmp-run.png)

**Таблица FORWARD после разрешения ICMP**

    sudo iptables -L FORWARD -n -v --line-numbers

![Таблица FORWARD после разрешения ICMP](images/part7/16-p7-icmp-rules.png)

**Ping после разрешения ICMP**

    ping -c 3 10.20.0.10

![Ping после разрешения ICMP](images/part7/17-p7-ping-allowed.png)

### 7.3. SNAT и DNAT

На r2 добавлены MASQUERADE в POSTROUTING для исходящего трафика 10.20.0.0/26 и DNAT в PREROUTING с 10.100.0.12:8080 на 10.20.0.10:80. В FORWARD добавлены правила для разрешения соответствующих TCP-пакетов и ответов.

**Скрипт firewall с SNAT и DNAT**

    sudo cat /etc/firewall.sh

![Скрипт firewall с SNAT и DNAT](images/part7/18-p7-nat-script.png)

**Применение правил SNAT и DNAT**

    sudo /etc/firewall.sh

![Применение правил SNAT и DNAT](images/part7/19-p7-nat-run.png)

**Правила цепочки FORWARD на r2**

    sudo iptables -L FORWARD -n -v --line-numbers

![Правила цепочки FORWARD на r2](images/part7/20-p7-nat-filter.png)

**Таблица NAT r2**

    sudo iptables -t nat -L -n -v --line-numbers

![Таблица NAT r2](images/part7/21-p7-nat-table.png)

Проверка SNAT выполняется с ws22 до Apache на r1. Проверка DNAT выполняется с r1 на r2:8080; успешный HTTP-ответ выдаёт Apache ws22.

**Проверка SNAT с ws22 до r1**

    curl -sSI http://10.100.0.11/

![Проверка SNAT с ws22 до r1](images/part7/22-p7-snat.png)

**Проверка DNAT через r2:8080**

    curl -sSI http://10.100.0.12:8080/

![Проверка DNAT через r2:8080](images/part7/23-p7-dnat.png)

## Часть 8. SSH-туннели

На ws22 Apache переведён на Listen 127.0.0.1:80. Следовательно, web-сервер напрямую слушает только loopback-интерфейс; дальнейшая доступность достигается SSH-переадресацией.

**Apache ws22 слушает localhost**

    sudo cat /etc/apache2/ports.conf

![Apache ws22 слушает localhost](images/part8/01-p8-localhost-config.png)

**Проверка адреса прослушивания Apache**

    sudo ss -ltnp | grep ':80'

![Проверка адреса прослушивания Apache](images/part8/02-p8-localhost-listener.png)

### 8.1. Локальная переадресация портов

На ws21 запущен локальный SSH-туннель командой `ssh -N -L 8080:127.0.0.1:80 user@10.20.0.10`. Локальный порт 8080 направлен к Apache на ws22. Затем проверены процесс, порт и HTTP-запрос к локальному адресу.

**Процесс локального SSH-туннеля**

    pgrep ssh

![Процесс локального SSH-туннеля](images/part8/03-p8-local-process.png)

**Порт туннеля на ws21**

    ss -ltnp | grep ':8080'

![Порт туннеля на ws21](images/part8/04-p8-local-listener.png)

**Проверка локального SSH-туннеля**

    curl -sSI http://127.0.0.1:8080/

![Проверка локального SSH-туннеля](images/part8/05-p8-local.png)

### 8.2. Обратная переадресация портов

Для обратной переадресации на ws22 открыт SSH-туннель командой `ssh -N -R 127.0.0.1:8080:127.0.0.1:80 user@10.10.0.2`. Порт 8080 слушается на ws11 и пересылает запросы к Apache на ws22. Затем проверены процесс, порт и HTTP-результат.

**Процесс обратного SSH-туннеля**

    pgrep ssh

![Процесс обратного SSH-туннеля](images/part8/06-p8-remote-process.png)

**Порт обратного туннеля на ws11**

    ss -ltnp | grep ':8080'

![Порт обратного туннеля на ws11](images/part8/07-p8-remote-listener.png)

**Проверка обратного SSH-туннеля**

    curl -sSI http://127.0.0.1:8080/

![Проверка обратного SSH-туннеля](images/part8/08-p8-remote.png)
