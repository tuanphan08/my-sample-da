
- Upload Mustache HTML template `campaign.html` to github `json2html/campaign.html`
- Host the custom content JSON in DA through its Source API, not the sheet editor.
- Set `AUTH_TOKEN` to a valid Bearer authorization value for an account with both
  DA source read/write access and the required EDS permissions. The same token is
  used for both APIs; setting the variable does not grant either permission.
- Run:
```
# From this json2html folder, upload the raw JSON to DA
./config-site.sh --upload-content-json ./campaigns.json

# Read the stored DA JSON without needing a local file
./config-site.sh --get-content-json campaigns.json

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

## `forwardHeaders`

The configuration points to
`https://admin.da.live/source/tuanphan08/my-sample-da/json2html/campaigns.json`
and stores only `"forwardHeaders": ["Authorization"]`, not a token value.
Upload the JSON first, then send the updated `json2html.conf` to JSON2HTML.
Adjust the endpoint if the script's organization or site constants change.

The script uses `AUTH_TOKEN` for its DA page-discovery requests. For page
operations it sends `x-content-source-authorization` to AEM; AEM passes that
credential to JSON2HTML, which forwards it to DA. Forwarding is restricted to the
current site's DA Source API `json2html/` folder. No credential is added to the
local or remote JSON2HTML configuration.

`--upload-content-json` validates and snapshots one JSON document, shows a dry run, and
requires confirmation. It preserves the input filename at
`/source/<ORG>/<SITE>/json2html/<filename>.json`, then checks the raw stored JSON
and its `application/json` MIME type. It does not preview or publish that JSON as
an EDS spreadsheet. Do not commit credentials or credential-bearing API output.

`--get-content-json <filename>` uses the same `AUTH_TOKEN` to fetch the file from
the current site's DA `json2html/` folder. It validates the JSON and MIME type,
then prints the raw response to stdout without prompting or writing to DA.
