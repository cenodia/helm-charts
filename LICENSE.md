# License

## This repository: Apache License 2.0

The Helm chart and everything else in this repository (templates, values, scripts, examples, documentation and the
Agent Skill) are licensed under the **Apache License, Version 2.0**. The full text is in [`LICENSE`](LICENSE).

Copyright 2026 innFactory AI Consulting GmbH

## cenodia itself: the cenodia license agreement

The chart is open source; the software it installs is not. cenodia, including the `gateway` and `dashboard` images
in `europe-west3-docker.pkg.dev/cenodia/cenodia` that this chart deploys, is commercial software by
innFactory AI Consulting GmbH. Using it is subject to the
**[cenodia license agreement (Lizenzvertrag)](https://cenodia.io/de/lizenzvertrag/)**. cenodia is free for up to
3 users; larger installations need a paid license, see [pricing](https://cenodia.io/en/pricing/). The license key
and the registry pull key come from innFactory AI.

The Apache License 2.0 of this repository grants no rights to cenodia or its images.

## Third-party images

The third-party images the chart can deploy alongside, such as PostgreSQL, Valkey, Keycloak and Caddy, are pulled
unchanged from their upstream registries and remain under their own licenses.
