# Border

**Border** — інтерактивне SSH-меню для керування підключеннями до віддалених серверів через проміжний (bridge) Linux-акаунт.

[English](README.md) | [Українська](README.uk.md)

## Installation

Запустіть інсталятор із кореня репозиторію від імені `root`:

```bash
sudo ./install.sh
```

Під час встановлення буде запропоновано вказати користувача, який виступатиме проміжним акаунтом (bridge account).

- Default username: `hopper`
- Натисніть `Enter`, щоб використати значення за замовчуванням, або введіть інше ім'я непривілейованого Linux-користувача.
- Кожна основна операція потребує підтвердження (`[Y/n]`).

### What the installer does

1. **Bridge account**
   - Створює користувача, якщо він ще не існує.
   - Встановлює непередбачуваний парольний хеш для SSH-доступу виключно за допомогою публічних ключів.
   - Переконується, що login shell користувача дозволяє виконання примусово заданої команди (`ForceCommand`).

2. **SSH keys**
   - Створює `~/.ssh/authorized_keys` із правами доступу `0600` для вхідних клієнтських підключень.
   - Пропонує згенерувати вихідну пару Ed25519 для підключення bridge-хоста до цільових серверів:
     - `~/.ssh/id_ed25519`
     - `~/.ssh/id_ed25519.pub`

3. **Application runtime**
   - Розміщує застосунок у `/usr/local/lib/border`.
   - Копіює `ssh-menu.sh` та всі модулі з `src/*.sh`.
   - Встановлює права доступу:
     - Каталоги: `0755`.
     - Файли: `0644`.
     - Власник: `root`.
   - Bridge-користувач може читати та виконувати застосунок, але не може його змінювати.

4. **Application data**
   - Налаштовує `/var/ssh-menu`.
   - Встановлює власником bridge-користувача.
   - Встановлює права доступу:
     - Каталог: `0700`.
     - `hosts.csv`: `0600`.

5. **SSH configuration**
   - Створює конфігурацію `/etc/ssh/sshd_config.d/9-<user>.conf`.
   - Налаштовує:
     - `ForceCommand` для запуску SSH-меню.
     - Автентифікацію виключно за публічними ключами.
     - Обов'язковий TTY для роботи меню.
     - Обмеження SSH forwarding.

6. **Configuration validation**
   - Перевіряє повну конфігурацію SSH через `sshd -t`.
   - Перевіряє ефективні параметри для вибраного користувача через `sshd -T -C`.
   - Переконується, що конфігурація з `sshd_config.d` дійсно застосовується.
   - У разі невідповідності очікуваним параметрам відкочує створений SSH drop-in.

7. **SSH daemon reload**
   - Пропонує перезавантажити або перезапустити SSH daemon.
   - Підтримує:
     - systemd services;
     - systemd socket units;
     - OpenRC;
     - SysV `service`;
     - надсилання `SIGHUP`.

### SSH key configuration

Після завершення встановлення інсталятор виводить вихідний публічний ключ:

```text
<user-home>/.ssh/id_ed25519.pub
```

Додайте цей ключ до `~/.ssh/authorized_keys` на кожному цільовому сервері, до якого bridge-хост повинен мати доступ.

Також необхідно додати публічний ключ вашого клієнта до:

```text
<user-home>/.ssh/authorized_keys
```

Це дозволить підключатися до bridge-хоста.

## Update

Для оновлення застосунку після змін у репозиторії:

```bash
git pull
sudo ./install.sh
```

Під час виконання інсталятора погодьтеся на оновлення runtime.

Інсталятор замінить root-owned runtime у `/usr/local/lib/border`, не змінюючи наявні дані користувача, зокрема:

```text
/var/ssh-menu/hosts.csv
```

## Uninstallation

Для видалення Border запустіть:

```bash
sudo ./uninstall.sh
```

### What the uninstaller does

1. **SSH configuration restoration**
   - Відновлює резервну копію попереднього SSH drop-in, якщо вона існує.
   - Перевіряє конфігурацію через `sshd -t`.
   - Пропонує перезавантажити або перезапустити SSH daemon.

2. **Runtime protection**
   - Перевіряє, чи залишилися SSH-конфігурації, що посилаються на:
     `/usr/local/lib/border/ssh-menu.sh`.
   - Якщо такі посилання існують або перезавантаження SSH daemon очікує на виконання, runtime, дані та bridge-акаунт залишаються на місці.

3. **Interactive cleanup**

   Кожен етап очищення потребує окремого підтвердження:

   | Resource | Path | Default |
   |---|---|---|
   | Application runtime | `/usr/local/lib/border` | `[Y/n]` |
   | Old runtime backups | `/usr/local/lib/border.backup.*` | `[y/N]` |
   | Application data | `/var/ssh-menu` | `[y/N]` |
   | Bridge account | Linux user account | `[y/N]` |
   | Bridge home directory | `/home/<user>` | `[y/N]` |

   Видалення домашнього каталогу охоплює SSH-ключі та `authorized_keys`. Системні або спільні каталоги пропускаються.

## Directory structure and paths

| Purpose | Path |
|---|---|
| Root-owned application runtime | `/usr/local/lib/border` |
| SSH configuration drop-in | `/etc/ssh/sshd_config.d/9-<user>.conf` |
| Incoming client public keys | `<user-home>/.ssh/authorized_keys` |
| Outbound bridge private key | `<user-home>/.ssh/id_ed25519` |
| Outbound bridge public key | `<user-home>/.ssh/id_ed25519.pub` |
| Application data directory | `/var/ssh-menu` |
| Hosts configuration | `/var/ssh-menu/hosts.csv` |

## SSH configuration requirements

SSH drop-in використовує механізм включення конфігураційних файлів із:

```text
/etc/ssh/sshd_config.d/*.conf
```

Тому основний `/etc/ssh/sshd_config` повинен містити відповідну директиву `Include`.

Інсталятор перевіряє ефективну SSH-конфігурацію та переконується, що необхідні параметри застосовані до вибраного bridge-користувача.

Якщо очікувані параметри не застосовуються, інсталятор відкочує створений SSH drop-in.

## Menu controls

Border використовує інтерактивне SSH-меню для навігації та керування підключеннями.

| Key | Action |
|---|---|
| `↑` / `↓` | Навігація між пунктами меню |
| `Enter` | Вибір поточного пункту |
| `1-9` | Швидкий вибір відповідного пункту |
| `F` | Пошук |
| `E` | Редагування |
| `R` | Оновлення |
| `A` | Додавання |
| `M` | Переміщення |
| `K` | Видалення |
| `C` | Копіювання |
| `Esc` | Повернення / скасування |
