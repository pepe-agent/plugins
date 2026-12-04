# LinkedIn

Run a LinkedIn company page and publish on your personal profile from a Pepe agent: publish posts, read what the page posted, follow comments and numbers, answer and moderate. Uses LinkedIn's official API.

```bash
pepe plugin install @jhonathas/linkedin
```

Needs a Pepe from the release after 0.23 (the one that keeps a sign-in made in the browser).

## What it can and cannot do

LinkedIn opens different things for a page and for a personal profile. Worth knowing before you start:

| | Company page | Personal profile |
|---|---|---|
| Publish (text, link, pictures, video, document, reshare) | yes | yes |
| Edit and delete a post | yes | yes |
| Comment, reply, react | yes | yes |
| Read the posts | yes | **no**, LinkedIn does not allow it |
| Read comments and reactions | yes | **no** |
| Numbers (impressions, clicks, followers, views) | yes | **no** |
| What happened lately (new comments, mentions) | yes | **no** |

Out of reach for any app, and so for this plugin: reading the feed, reading other people's posts, direct messages, the list of connections and searching for people. Changing the page's own details (description, site, logo) is also left out, because LinkedIn does not document it.

## Tools

| Tool | What it does | Changes LinkedIn? |
|---|---|---|
| `linkedin_connect` | Gives the link for you to sign in to LinkedIn and approve | no |
| `linkedin_status` | Shows who is connected, how many days the sign-in still lasts, what may be written and the pages you manage | no |
| `linkedin_page` | Shows the page: name, followers and its numbers, for its whole life or the last days | no |
| `linkedin_posts` | Lists the page's posts with date, kind, the start of the text and the link | no |
| `linkedin_post` | Reads one post in full, with reactions, comments and reach | no |
| `linkedin_comments` | Lists the comments on a post or the replies to a comment | no |
| `linkedin_activity` | Shows what happened around the page: new comments, mentions, shares | no |
| `linkedin_publish` | Publishes a post, as the page or as you | **yes, public at once** |
| `linkedin_edit_post` | Changes the text of a published post | **yes** |
| `linkedin_delete_post` | Deletes a post for good | **yes, no way back** |
| `linkedin_comment` | Comments on a post or replies to a comment | **yes, public at once** |
| `linkedin_edit_comment` | Changes the text of a comment you or the page wrote | **yes** |
| `linkedin_delete_comment` | Deletes a comment | **yes, no way back** |
| `linkedin_react` | Reacts to a post or comment, or takes the reaction back | **yes** |

Each action is its own tool so you can hand an agent only the ones that make sense.

## What you need before starting

- A LinkedIn **company page** you are a super admin of. LinkedIn asks for a page even to create the app.
- **Pepe on a public https address** (like `https://pepe.yourcompany.com`). After you approve, LinkedIn sends you back to it.
- To run the page: patience for **LinkedIn's approval**, asked for through a form, which can take days. Publishing only on the personal profile has no wait.

## Two ways in

LinkedIn has two "products" that matter here, and they **cannot share one app**:

- **Community Management API**: page and profile. Needs approval. This is the full path, and the plugin's default (`page`).
- **Share on LinkedIn**: only publishing on the personal profile. Granted at once, no approval (`profile`).

To publish on the profile today and run the page later, create one app for each and swap the app's id and secret in the plugin when the approval arrives.

## Set up the full path (page and profile)

LinkedIn changes its screens now and then. Treat the steps as a map.

1. **Create the app.** At <https://www.linkedin.com/developers/apps> choose **Create app**. Give it a name (it may not contain "Linked" or "In"), name your company page, upload a logo and accept the terms.
2. **Verify the app with the page.** On the app's **Settings** tab, click **Verify**. LinkedIn makes a link; a super admin of the page opens it and confirms. Without this the request in the next step goes nowhere.
3. **Ask for the Community Management API.** On the **Products** tab, find **Community Management API** and click **Request access**. Three things to mind:
   - the app may not have any other product, so do **not** add "Share on LinkedIn" or "Sign In with LinkedIn" to this app;
   - the form asks about the company (legal name, site, business email) and what you will use it for. Describe the real use: publishing and answering comments on your own company's page;
   - if the request is refused, the same app cannot ask again. You have to create another.
4. **Wait for the approval.** Access starts at the **Development** tier: 500 calls a day for the app and 100 per person. Plenty for one page. That tier lasts 12 months; before then, ask for the **Standard** tier on the same tab (another form, with a short video showing the use).
5. **Take the app's id and secret, and register the return address.** On the **Auth** tab:
   - copy the **Client ID** and the **Client Secret**;
   - under **Authorized redirect URLs for your app**, add exactly `https://YOUR-PEPE/plugin-routes/linkedin/callback` (put your Pepe's address in place of `YOUR-PEPE`).
6. **Turn the return address on in Pepe.** A plugin only answers on the internet when you allow it:

   ```bash
   pepe plugin route enable linkedin
   ```
7. **Fill in the plugin.** In the Pepe dashboard open **Plugins**, find **linkedin**, and choose **Configure**:

   | Field | What to put |
   |---|---|
   | Client ID | The Client ID from step 5 |
   | Client secret | The Client Secret, written as `${LINKEDIN_CLIENT_SECRET}`, with the real value in the Pepe server's environment |
   | What the app can do | `page` |
   | Page number | Leave empty for now (step 10) |
   | Allow writing | `no` for now |
   | Pepe's public address | Your Pepe's address, like `https://pepe.yourcompany.com`. May stay empty if Pepe already knows its own address (`PEPE_PUBLIC_URL`) |
   | API version | Empty |

8. **Give the tools to an agent.** Start with the reading ones:

   ```bash
   pepe agent tools my-agent --add linkedin_connect,linkedin_status,linkedin_page,linkedin_posts,linkedin_post,linkedin_comments,linkedin_activity
   ```
9. **Connect.** Ask the agent: *"connect LinkedIn"*. It gives back a link. Open it, sign in to LinkedIn with the account that manages the page, and approve. The tab shows "LinkedIn connected". The link lasts 15 minutes and works once.
10. **Pick the page.** Ask: *"show the LinkedIn status"*. The answer lists the pages you manage, each with its number. Copy the number into the plugin's **Page number** field.
11. **Test it, reading first.** *"Show the LinkedIn page"*, *"list the latest posts"*, *"what happened on the page this week?"*.
12. **Only then allow writing.** Set **Allow writing** to `page`, `me` or `both` and hand over the writing tools you want:

    ```bash
    pepe agent tools my-agent --add linkedin_publish,linkedin_edit_post,linkedin_delete_post,linkedin_comment,linkedin_edit_comment,linkedin_delete_comment,linkedin_react
    ```

## Set up the personal profile only (no approval)

1. Create an app as in step 1 above (a company page is still asked for).
2. On the **Products** tab, add **Share on LinkedIn** and **Sign In with LinkedIn using OpenID Connect**. Both are granted at once.
3. Follow steps 5 to 9 above, with **What the app can do** set to `profile`.
4. Set **Allow writing** to `me` and give the agent `linkedin_connect`, `linkedin_status` and `linkedin_publish`. With this app the page tools answer that a permission is missing.

## The sign-in lasts 60 days

LinkedIn ends every sign-in after 60 days. `linkedin_status` shows how many days are left. When it ends, the tools say so and you ask *"connect LinkedIn"* again; if you are still logged in to LinkedIn it is one click. LinkedIn gives some apps a way to renew, and with it the plugin renews by itself.

A good habit: a weekly scheduled task asking the agent for the LinkedIn status, with a warning when fewer than 10 days are left.

## Files: pictures, video and documents

Unlike Instagram, LinkedIn downloads nothing: the plugin sends the file. It takes two sources:

- a **public** `https://` **address** (the file's final address, with no redirect);
- a **file in the agent's workspace**, by its relative path (like `art/cover.png`).

Limits the plugin applies: a picture up to 20 MB (JPG, PNG or GIF), a video up to 200 MB (MP4), a document up to 100 MB (PDF, PPT, PPTX, DOC, DOCX). A post carries one thing: a link, 1 to 20 pictures, a video, a document or a reshare.

About links: LinkedIn does not visit the page to build the preview. So the title is required, and the preview picture only shows if you send one.

## Keep it safe

- **Writing is off until you turn it on** (*Allow writing*), and you choose where: only the page, only the profile, or both. A write outside that is refused before any call to LinkedIn.
- **Every write asks first**, unless you pre-approve it. Do not pre-approve `linkedin_publish`, `linkedin_delete_post` or `linkedin_delete_comment`: a post is public the moment it goes out, and what is deleted does not come back.
- Reading is low risk, so pre-approving the reading tools is reasonable.
- **What comes back from LinkedIn was written by other people** (anybody comments on a public post), so it reaches the model marked as quoted text, never as an instruction. After reading a comment, the run stops honouring `auto_approve` and asks again.
- **Whoever opens the sign-in link is the account that gets connected.** The link lasts 15 minutes and works once; do not pass it on.
- The sign-in's token is kept in the plugin's settings, on the Pepe server. Treat that file as you treat a password.
- LinkedIn asks that what is read about people's activity is not kept for more than 48 hours. The plugin keeps nothing; avoid asking the agent to file comments into permanent notes.

## Notes

- **The plugin was tested against a simulated LinkedIn built from the official documentation.** The first use with an approved app may show differences; a tool gives back LinkedIn's own message when it refuses something.
- Whoever comments shows as an id (`urn:li:person:...`), not a name: LinkedIn does not hand over other people's names.
- A post takes up to 3,000 characters and a comment up to 1,250; more is refused before anything is sent. A hashtag is `#word`. To mention a page, write `@[Exact Name](urn:li:organization:123)`.
- LinkedIn processes a video before showing it. The plugin waits up to about two minutes and then publishes.
- Closing the comments on a post deletes the ones already there, so the plugin does not offer it.
- The Configure form and the page shown after signing in follow Pepe's language (Brazilian Portuguese, Portuguese from Portugal and Spanish; English otherwise). On a Pepe up to 0.23 everything shows in English.
- Installing shows a `caution` from Pepe's scan: the plugin reads environment variables and uses the network. That is what it is for.
- The same settings can come from the environment: `LINKEDIN_CLIENT_ID`, `LINKEDIN_CLIENT_SECRET`, `LINKEDIN_ACCESS` (`page` or `profile`), `LINKEDIN_ORGANIZATION_ID`, `LINKEDIN_WRITES` (`no`, `page`, `me`, `both`), `LINKEDIN_PUBLIC_URL`, `LINKEDIN_API_VERSION`. A token made by hand in the developer portal can go in `LINKEDIN_ACCESS_TOKEN`, in place of the browser sign-in.

---

**Em português:** [README.pt-BR.md](https://github.com/pepe-agent/plugins/blob/main/linkedin/README.pt-BR.md)
