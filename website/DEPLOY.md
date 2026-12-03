# BearTrail Cloud Run staging

Select the correct Google Cloud project and region. Run from repository root without a weather key:

```sh
gcloud run deploy beartrail-staging --source website --region REGION --no-allow-unauthenticated --max 1 --min 0 --memory 256Mi --cpu 1 --set-env-vars WEATHER_MAX_CALLS_PER_HOUR=60
```

Build and hosting may incur charges. Verify site and POST /api/weather returns 503 without key. Before enabling weather, restrict a dedicated key to Weather API, store it in Secret Manager, grant runtime service account access to that secret only, configure project API quotas, then attach numbered secret version with --update-secrets GOOGLE_WEATHER_API_KEY=beartrail-weather-key:1. Never commit the key. In-memory hourly cap resets on restart and is not a project-wide spending cap. Keep staging private until live forecast and abuse protection are tested. Budget alerts do not stop spending.
