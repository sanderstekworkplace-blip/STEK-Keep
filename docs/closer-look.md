# A closer look at Keep

What Keep does with a conversation, where your data goes, and how to run it against a model on your own machine. Every picture here uses a fictional Figure and dialogue written for the pictures.

[Download](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/latest) · [Back to the README](../README.md) · [Privacy](../PRIVACY.md)

## Change your mind. Keep the conversation.

![Seven screens in a loop: a six-message conversation with Ms. Keep Bimbo about who counted the reps; the Revise message box warning that the three later messages move to Conversation history; the new branch; Conversation history with a row marked “Another branch ends here”; the original six messages back; and the Figure export box with the transcript option on.](media/edit-and-branch.webp)

Ms. Keep Bimbo counted the reps. You said the last two were not ugly, and then thought better of it.

Change something you said ten messages ago and everything after it no longer fits. Keep does not throw it away. It stores a conversation as a tree. **Revise**, **Regenerate** and **Edit reply** never rewrite a message. They start a branch beside it, and the conversation you had stays whole.

Keep says so before you commit:

![The Revise message box. Under the text it says: This starts a new branch here. The 3 messages after it leave this chat and stay in Conversation history.](media/edit-revise-notice.webp)

**Conversation history** marks the row where the other branch ends. Choose it and every message of the original is back.

![Conversation history with one row carrying a split icon and the words Another branch ends here, 4 messages not in this chat.](media/edit-history-branch.webp)

The next reply on each branch is written from that branch’s messages and none of the other’s. Deleting is a separate thing you ask for: **Erase history** removes a Figure’s conversation history, diary and unpinned memories, and it asks first.

## Take a conversation with you

**Export editable Figure** saves a ZIP with the Figure’s card and album. Turn on **Include current conversation as a readable transcript** and the ZIP also holds the branch that is open, as a text file any editor reads. This one is Mr. Keep Himbo, still working out which coffee is his. Under its title and date, the file starts by saying what is not in it:

> This is the conversation that was open when the Figure was exported: 6 messages. Other branches, earlier versions of revised or regenerated messages, attachments, reply directions, exchanges left out of future replies, memories and the diary are not in this file. Keep does not read this file when the ZIP is imported.

Then the conversation:

```text
You:
*I hold up two coffees.* Guess which one is yours.

Mr. Keep Himbo:
*I look at both cups, then at you.*
Left one has the lid pushed down harder. That is how mine gets put on.
*I point at it.* Right?
```

It is a copy to read, not a backup, and the ZIP is not encrypted. The backup is **Save encrypted backup**, under **Vault**.

## Where your data goes

- **On your device:** Figures, conversations, memories and attachments, in an encrypted vault.
- **To your model provider, every time you ask for a reply:** the instructions, the selected conversation context, and the Figure and profile material for that request. The provider can be a server on your own machine.
- **To your own Firebase project, only if you set up sync:** encrypted records, plus metadata such as device identifiers, sizes and timing. What you delete in Keep is erased from the project at the next sync.

There is no Keep account and no Keep server. [The privacy page](../PRIVACY.md) lists every outside service Keep can contact.

## Run it against a model on your own machine

Keep talks to any server that speaks Chat Completions, and it allows plain HTTP for `localhost` and private addresses. This was done on Windows with llama.cpp’s `llama-server` running on the same PC:

1. Start your model server. Note its address and the name it gives the model.
2. Save this as `local.keep-provider.json`, with your server’s port in the address:

   ```json
   {
     "version": 1,
     "id": "local-llama",
     "name": "Local llama.cpp",
     "researched": "2026-12-09",
     "sources": ["https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md"],
     "endpoint": "http://127.0.0.1:8080/v1/chat/completions",
     "protocol": "chat-completions",
     "auth": "none",
     "parameters": ["temperature"],
     "stream": "sse",
     "discovery": { "path": "/v1/models", "auth": "none", "rows": "data", "id": "id" }
   }
   ```

3. In Keep: **Settings → Providers → Import Provider Configuration**, choose the file, then **Save provider**. With `"auth": "none"` Keep asks for no key.
4. Open **Actor model**, choose the new provider, type the model’s name under **Model ID**, and **Save**.
5. Send a message.

In that run the reply was written by the server on the same PC, and that server’s own log showed the request. If you would rather fill in a form than write a file, **Add custom endpoint** on the same screen takes a name and the address.

How good the replies are is up to the model you run. That is the part Keep does not supply.

## What Keep is not

- **Finished.** It is a release candidate.
- **In an app store.** Windows and Android both make you confirm the install. [The README shows each box you will see](../README.md#what-youll-see). A Windows PC with Smart App Control switched on will not run it.
- **A model.** You bring one: a provider you pay directly, or a server of your own.
- **An importer.** Keep reads and writes its own Figure files. It does not open other apps’ cards or chats.

## Try it

[Download the latest release](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/latest), have a short conversation, change something early, and find your way back. If it broke or you got lost, [say where](https://github.com/sanderstekworkplace-blip/STEK-Keep/issues). Install snags count.
