## clipboard_image.lua 

大致過程如下:

```mermaid
sequenceDiagram
    participant N as Neovim
    participant G as Ghostty
    participant M as macOS 剪貼簿

    N->>N: 註冊 TermResponse
    N->>G: OSC 5522 請求 image/png
    G->>M: 讀取剪貼簿圖片
    M-->>G: 回傳圖片資料
    G-->>N: status=OK
    N->>N: 觸發 TermResponse
    G-->>N: status=DATA 第一段
    N->>N: 觸發 TermResponse
    G-->>N: status=DATA 第二段
    N->>N: 觸發 TermResponse
    G-->>N: status=DONE
    N->>N: 觸發 TermResponse
    N->>N: 合併圖片資料
    N->>G: vim.ui.img.set()
    G->>G: 顯示圖片
```

```mermaid
sequenceDiagram
    participant N as Neovim
    participant G as Ghostty
    participant M as macOS

    N->>G: nvim_ui_send 發送 OSC 5522
    G->>M: 我要讀取剪貼簿的 PNG
    M-->>G: 回傳圖片二進位資料
    G->>G: 分段並進行 Base64 編碼
    G-->>N: OK
    G-->>N: DATA
    G-->>N: DATA
    G-->>N: DATA
    G-->>N: DONE
    N->>N: 每次收到回應觸發 TermResponse
```

情況二: Mac 上的 Ghostty，透過 SSH 連線到 Linux，再執行遠端的 Neovim

```mermaid
sequenceDiagram
    participant N as Linux Neovim
    participant S as SSH
    participant G as Mac Ghostty
    participant C as Mac 剪貼簿

    N->>S: OSC 5522
    S->>G: 傳送控制序列
    G->>C: 讀取圖片
    C-->>G: 圖片資料
    G-->>S: OSC 5522 回應
    S-->>N: 傳送回應
    N->>N: TermResponse
```

