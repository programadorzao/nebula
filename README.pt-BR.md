# Nebula

[English](README.md)

Utilitário de manutenção para macOS, feito em Swift e SwiftUI: libera espaço,
mostra o que está pesando, mantém o Mac acordado, agenda ligar e desligar e
mais. Grátis, sem anúncios, sem conta e sem telemetria.

Em português e em inglês: segue o idioma do Mac, e dá para trocar nas
Configurações.

![Tela de Início](docs/img/inicio.png)

## O que tem

- **Início**: painel com o scan de lixo, espaço em disco, energia e atalhos
- **Lixo do Sistema**: caches, logs, backups de dispositivo, downloads
  incompletos, instaladores, artefatos de projeto, cache do Xcode
- **Grandes e Antigos**: arquivos grandes/parados, com filtro por tipo e idade
- **Duplicados**: comparação por hash, conferida de novo na hora de remover
- **Desinstalador**: remove um app e o que ele deixou pelo `~/Library`
- **Apps abertos**: memória e processador de cada app e de processos pesados,
  fechar ou forçar
- **Itens de Login**: login items e LaunchAgents/LaunchDaemons
- **Lupa de Espaço**: navegação pasta a pasta por tamanho
- **Discos**: volumes montados, ejetar, lixo específico de disco externo
- **Lixeira**: ver, restaurar e esvaziar
- **Tune-up**: 8 ações de manutenção
- **Manter acordado**: por tempo, até uma hora ou até um app ou comando
  terminar; só a tela externa
- **Agendamento**: ligar, dormir e desligar, com pausas e feriados
- **Tampa mágica**: com uma segunda tela, abaixar a tampa apaga a do Mac
- **Áudio**: mantém seu microfone e sua saída de som quando um fone Bluetooth
  conecta, com plano B, e widgets para trocar com um clique
- **Bloqueios**: teclado, mouse e tela, para limpar o Mac

Também há widgets, um painel na barra de menus e a opção de abrir ao iniciar o Mac.

Não há canal de Atualizador — checar atualizações de apps de terceiros (App
Store, Homebrew, GitHub Releases) ficou fora de escopo.

## Instalar

Precisa do **macOS 26** ou mais novo e do **Xcode 26** ou mais novo. Ainda não
há versão pronta para baixar: você compila no seu Mac.

```bash
git clone https://github.com/programadorzao/nebula.git
cd nebula
./Scripts/build-app.sh
./Scripts/install.sh
```

Para atualizar, rode os mesmos dois scripts de novo. Prefira o `install.sh` a
copiar o app na mão: senão o macOS pode não perceber os widgets novos.

**Certificado:** o script usa seu certificado *Apple Development*, se houver um.
Dá para criar com uma conta Apple grátis, no Xcode, em Settings › Accounts ›
Manage Certificates. Sem ele o app é assinado de forma provisória: os widgets
podem não funcionar e as permissões precisam ser dadas de novo a cada build.
Para escolher entre vários, coloque o nome ou o SHA-1 em
`Scripts/signing.local`.

**Permissões:** *Acesso Total ao Disco* serve para a Lixeira e para medir o
disco inteiro, e *Acessibilidade* serve para os bloqueios.

## Segurança

- Tudo que pode ser perdido vai para a Lixeira por padrão; apagar
  permanentemente é uma opção explícita, nunca o padrão.
- Toda remoção pede confirmação antes de executar.
- Ações do Tune-up que precisam de privilégio de administrador usam o diálogo
  nativo do macOS (`osascript … with administrator privileges`); o app nunca
  lê nem guarda a senha.
- Mesmo assim, o Nebula remove arquivos. Leia a lista antes de confirmar e
  mantenha um backup. Ele vem sem garantia (veja a [licença](LICENSE)).
- Algumas funções usam recursos do macOS sem documentação pública, como o
  brilho da tela interna e o sensor da tampa. Uma atualização do sistema pode
  quebrá-las.

## Desenvolver

```bash
swift run
```

### Conferir sem abrir o app

```bash
swift build
.build/debug/Nebula --check all            # regras: o que é removido, quando uma sessão acaba…
.build/debug/Nebula --launch-check         # abre a janela por uns 16 s e confere se ela responde
.build/debug/Nebula --render telas home    # desenha telas em PNG; aceita accent=RRGGBB, scheme=light e --language en
```

O código fica em `Sources/Nebula`: `Models`, `Services`, `Views`, `Support` e
`Checks` (as verificações do `--check`). Os widgets ficam em `Widgets`. Não há
dependências de terceiros.

Textos da interface são escritos em português simples, dentro de `L("…")`, e a
tradução fica em `Sources/Nebula/Language/English.swift`. O
`--check language` acusa o que faltar. Para outro idioma, veja o começo de
`Language.swift`. Comentários no código são em inglês.
Rode `--check all` e `--launch-check` antes de mandar um pull request.

## Licença

[MIT](LICENSE)
