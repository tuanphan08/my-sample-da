
- Upload Mustache HTML template `campaign.html` to github `json2html/campaign.html`
- Host page-content-in-json-format `campaigns.json` at https://www.npoint.io/ and retrieve https://api.npoint.io/<BIN_ID>
- Run:
```
# Configure json2html overlay for the site
./config-site.sh --get # to get the site config
./config-site.sh --add # to add JSON2HTML overlay to the site config
./config-site.sh --remove # to remove JSON2HTML overlay from the site config

# POST content of ./json2html.conf for the site to AEM JSON2HTML
./config-site.sh --get-json2html-config  # to get the contents of json2html config from the JSON2HTML service’s configuration API POST https://json2html.adobeaem.workers.dev/config/<ORG>/<SITE>/<BRANCH>
./config-site.sh --add-json2html-config ./json2html.conf  # to send the contents of json2html config FILE to the JSON2HTML service’s configuration API
./config-site.sh --remove-json2html-config "/campaigns/"  # useful only when you have multiple rules, such as /campaigns/ and /events/: it can remove one while leaving the other from the JSON2HTML service’s configuration API; the `path` is from ./json2html.conf added via --add-json2html-config

# Preview/Publish all the pages as specified in the hosted JSON endpoint
./config-site.sh --preview 
./config-site.sh --publish 

# Remove only preview or published content for the same hosted page list
./config-site.sh --unpreview
./config-site.sh --unpublish

```

All four page actions display a dry-run plan and require interactive `y`/`yes`
confirmation. Unpreview removes preview content only; unpublish removes published
content only. They verify the missing AEM status and HTTP 404 for persisted
Markdown. Neither deletes the hosted JSON, template, or JSON2HTML configuration.
If the source still exists, AEM may require `preview:delete-forced` or
`live:delete-forced` in addition to the respective read/delete permissions.
