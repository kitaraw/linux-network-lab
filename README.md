# DO2 LinuxNetwork — автоматизированная лаборатория VirtualBox

[Полный отчёт с 125 скриншотами](src/report.md)

Воспроизводимый стенд Ubuntu 24.04 для выполнения сетевой лабораторной. Каждая часть имеет сценарий проверки, а готовый отчёт показывает отдельные команды и результаты без объединения нескольких действий в один скриншот.

## Что задано

| Часть | Тема |
| --- | --- |
| 1 | IPv4-адресация, маски, диапазоны и ipcalc |
| 2 | Временная и постоянная статическая маршрутизация между двумя машинами |
| 3 | Измерение пропускной способности через iperf3 |
| 4 | Firewall: iptables, проверка ping и nmap |
| 5 | Адресация и маршрутизация сети из пяти машин, IPv4 forwarding, traceroute и ICMP |
| 6 | DHCP на маршрутизаторах и выдача адресов рабочим станциям |
| 7 | Apache, фильтрация FORWARD, SNAT и DNAT |
| 8 | Локальная и обратная переадресация портов SSH |

Минимальная обвязка для пошагового выполнения DO2 LinuxNetwork в VirtualBox без ручного создания каждой VM и без ручного ведения папок со скриншотами.

## Быстрый запуск

```powershell
Copy-Item lab.config.example.json lab.config.json
notepad lab.config.json
Set-ExecutionPolicy -Scope Process Bypass
.\lab.ps1
.\lab.ps1 doctor
.\lab.ps1 up basic
.\lab.ps1 part 1
```

Команда `.\lab.ps1` без аргументов скачивает Ubuntu 24.04 box напрямую,
запускает все семь отдельных VM, применяет сетевой план, выполняет smoke-проверки
частей 1–8 и обновляет `src/report.md`.

Сдаваемый отчёт пересоздаётся заново: для каждого доказательства в нём
показывается один prompt VM, одна команда и её непосредственный результат.
Конфигурация, применение Netplan, таблицы маршрутов и проверки связи не
склеиваются в один screenshot. После изменения шаблона или сценария запусти
полный режим ещё раз:

```powershell
.\lab.ps1 audit
```

Для частей 5–8:

```powershell
.\lab.ps1 halt basic
.\lab.ps1 up advanced
.\lab.ps1 part 5
```

Полное описание: [`docs/WORKFLOW.md`](docs/WORKFLOW.md).

## Локальная конфигурация и подключение к виртуальной машине

Перед первым запуском создай локальный файл конфигурации из [примера](lab.config.example.json):

```powershell
Copy-Item lab.config.example.json lab.config.json
```

Логин и пароль для подключения к VM задаются в lab.config.json:

```json
{
  "username": "user",
  "password": "user",
  "management_username": "vagrant",
  "management_password": "vagrant"
}
```

Меняй `username` и `password`. Поля `management_*` нужны Vagrant для первого
запуска и должны оставаться `vagrant/vagrant`.

SSH в гостевой системе настроен строго на парольную авторизацию:

```powershell
.\lab.ps1 attach ws1
# или
connect_vm.bat ws1
```

Для быстрого запуска из проводника можно использовать `connect_vm.bat ws1`.
Вместо `ws1` доступны `ws2`, `ws11`, `ws21`, `ws22`, `r1` и `r2`.

Команда `exit` или `Ctrl+D` отключает текущий SSH-сеанс, но не выключает VM.
Автоматические проверки также подключаются по паролю пользователя из `lab.config.json` через PuTTY/`plink`
(если он установлен) или WSL/`sshpass`;
их команды и результаты сохраняются в [`src/report.md`](src/report.md), а
журнал команд внутри VM — в `~/lab-command-log.txt`. Посмотреть его можно
командой `cat ~/lab-command-log.txt` или с хоста: `.\lab.ps1 commands ws1`.
Для записи собственного терминального сеанса внутри VM используй
`script -a ~/terminal-session.log`.

Обычный запуск `run_lab.bat` заново создаёт `src/report.md`, переснимает
предметные результаты частей 1–8 и только после полной проверки собирает
`src.zip`. Если обязательный скриншот не создан или ссылка на PNG повреждена,
архив не перезаписывается.

После изменения `username` или `password` пересоздай VM, чтобы значение
попало в provisioning:

```powershell
.\lab.ps1 destroy all
.\lab.ps1 up all
```

Внутренний bootstrap-аккаунт Vagrant остаётся `vagrant/vagrant` и нужен только
для управления VM; рабочий SSH-пользователь берётся из `lab.config.json`.

Чтобы убрать лишние PNG-файлы, запусти `clear.bat`. По умолчанию удаляются
только изображения, на которые не ссылается отчёт. Команда `clear.bat all`
удаляет все фотографии из `src\images`.

## Требования

- Windows 10/11;
- VirtualBox;
- Vagrant;
- PuTTY/`plink` или WSL2 with `sshpass`;
- PowerShell 5.1+.

По умолчанию используется `bento/ubuntu-24.04` — Ubuntu 24.04 box для VirtualBox.
Можно переопределить:

```powershell
$env:LAB_BOX = "your/ubuntu-box"
$env:LAB_RAM_MB = "1024"
$env:LAB_CPUS = "1"
.\lab.ps1 up basic
```

## Важно

`Vagrantfile` создаёт семь отдельных VM и правильную физическую топологию.
IP-план автоматически применяется при provisioning:

- `ws1`: `192.168.100.10/16`, `ws2`: `172.24.116.8/12`;
- `ws11—r1`: `10.10.0.0/18`;
- `r1—r2`: `10.100.0.0/16`;
- `r2—ws21/ws22`: `10.20.0.0/26`.

Пошаговый режим с checkpoint-ами остаётся доступен через
`.\lab.ps1 part 1` … `.\lab.ps1 part 8`.
