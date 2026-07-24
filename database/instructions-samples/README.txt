The Instructions menu loads PDFs from the `instructions` Blob Storage container.
Add real PDF files here (e.g. `getting-started.pdf`, `data-glossary.pdf`) and upload with:

  az storage blob upload-batch --account-name st<prefix>dev `
    --destination instructions --source ./database/instructions-samples --auth-mode login

Files listed here are placeholders.
