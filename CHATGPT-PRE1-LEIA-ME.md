# Rustudio 0.11.1 — ChatGPT Subscription PRE1

Código-fonte experimental, baseado no ZIP original `rustudio-main.zip`. Nenhuma conta, token, senha, API key ou segredo foi incorporado. Os provedores Roblox, Anthropic, OpenAI/API Key e Gemini foram preservados. Não há IPA compilado neste pacote.

## Compilar no iOS usando GitHub Actions (Windows também serve para preparar o repositório)

1. Extraia o ZIP. Use a pasta `rustudio-main` como raiz do novo repositório; `Cargo.toml` e `.github` devem estar na raiz (não em uma subpasta). Mantenha a licença GPL-3.0 e os avisos originais. Um fork do projeto original também serve; copie as alterações para o fork. Use Git para enviar toda a pasta, inclusive `.github`, arquivos ocultos e `vendor`; não envie o ZIP como único arquivo. Não inclua credenciais pessoais.
2. No GitHub, abra **Actions > iOS IPA > Run workflow**, selecione `device`, execute. O workflow original usa `macos-latest`, XcodeGen e `tools/ios/bundle.sh`, compilando com `--locked`. Habilite Actions no repositório, se necessário. O GitHub pode aplicar limites/cobrança ao uso de macOS em repositórios privados.
3. Se o build concluir, abra o run, baixe o artifact `rustudio-ios-ipa`, extraia o `.ipa` e instale com seu método de sideload habitual (por exemplo, SideStore, desde que compatível). O IPA original do workflow não é assinado para sua conta.
4. Se falhar, envie o trecho do log do primeiro erro de compilação, sem credenciais. Não envie logs OAuth completos, tokens, URLs de callback ou arquivos de sessão.

## Testar login e inferência

1. Abra o Rustudio, abra **AI Assistant > AI providers** (menu de configurações). A caixa **ChatGPT (Subscription) · Experimental** aparece somente nas plataformas nativas.
2. Toque em **Continue with ChatGPT**. Autorize no navegador do sistema, com uma conta elegível, concedendo explicitamente uso do plano. No iOS usamos a interface de navegador do Safari fornecida pelo sistema, para evitar a suspensão do listener local quando possível. Após a página local pedir o retorno ao Rustudio, toque em Done/Concluído.
3. Verifique se aparece `Connected. ChatGPT plan usage enabled.` e se a lista de modelos é carregada. Selecione `Use account`, volte ao chat e escolha um modelo da seção ChatGPT plan.
4. Em um projeto vazio de teste, peça `Responda exatamente: ChatGPT conectado`. Só considere o teste aprovado após obter a resposta completa. Depois experimente uma consulta de leitura ao projeto, e finalmente a criação de um objeto simples, respeitando as confirmações de ferramentas já existentes no Rustudio.
5. Reabra o app e teste a sessão renovável. Use `Manage usage` para conferir os limites e `Sign out of active account` para sair. Em Windows, por precaução, os tokens permanecem apenas na memória; é necessário reconectar após reiniciar. Unix/iOS usa arquivo local separado, criado com 0600, não Keychain.

## Implementação e limites

- OAuth Authorization Code com PKCE S256, state/nonce, identificador de host persistente, registro dinâmico e validação RS256 de ID token via JWKS oficial.
- Perfis locais separados, seleção de conta, renovação serializada e tentativa de revogação; tokens não passam pelo campo BYOK. A sessão só é habilitada se forem concedidos os escopos necessários.
- Catálogo de modelos autorizado em `/v1/models`; inferência em `/v1/responses`, `store:false`, `stream:true`, sem `previous_response_id`. Tradução de texto, imagens e ferramentas locais em namespace. Chamadas de ferramenta só são emitidas após resposta completa. Não usa endpoints privados do ChatGPT.
- Alterados: Cargo.toml, Cargo.lock, src/assistant/byok.rs, src/assistant/mod.rs, src/assistant/ui.rs, tools/ios/Sources/IosBridge.swift. Novo: src/assistant/chatgpt.rs. Workflow iOS original preservado.
- PRE1 não compilado/testado neste ambiente: faltam Rust/Cargo e Xcode. Os testes Rust incluídos ainda precisam ser executados. Compatibilidade do navegador e callback loopback no iOS, elegibilidade do plano, formato efetivo das respostas e das chamadas de ferramentas precisam de teste real. Não é uma versão pronta para distribuir. O suporte web/WASM não foi implementado. Em erro de login inicial antes da troca de código, o registro pode precisar ser repetido; sign-out remoto pode falhar e exigir remoção manual em ChatGPT Settings. Arquivo local de sessão deve ser mantido privado. A disponibilidade de modelos e limites do plano é decidida pela OpenAI, sem garantia de uso ilimitado.

Documentação oficial:
- https://developers.openai.com/siwc/token-sharing-open-source
- https://developers.openai.com/siwc/token-sharing-open-source/sign-in
- https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference
- https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
