package qa.com.elements.customer;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.CookieHandler;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;

/** The only network calls here are to the existing first-party JSON API. */
final class GoogleExchange {
    private static final int LIMIT = 32768;
    private GoogleExchange() {}

    static final class Problem extends IOException {
        private static final long serialVersionUID = 1L;
        final String code;
        Problem(String code) { this.code = code; }
    }

    static final class Start {
        final String handle, verifier, url;
        final int seconds;

        Start(String verifier, JSONObject reply) throws Exception {
            String candidate = reply.getString("handle");
            String page = reply.getString("start_url");
            int ttl = reply.getInt("expires_in");
            if (!GoogleContract.start(candidate, page, ttl)) throw new IOException();
            handle = candidate;
            this.verifier = verifier;
            url = page;
            seconds = ttl;
        }
    }

    static final class Finish {
        final boolean needsProfile;
        final String login, csrf;

        Finish(JSONObject data, List<String> headers) throws Exception {
            needsProfile = "needs_profile".equals(data.getString("status"));
            if (needsProfile) { login = null; csrf = null; return; }
            if (!GoogleContract.customer(data.getString("status"),data.getJSONObject("account").getString("role")))
                throw new IOException();
            login = GoogleContract.protectedHeader(headers,GoogleContract.SESSION);
            csrf = GoogleContract.protectedHeader(headers,GoogleContract.CSRF);
            if (login == null || csrf == null) throw new IOException();
        }
    }

    static Start start(String previous) throws Exception {
        if (!previous.isEmpty()) {
            if (!GoogleContract.token(previous)) throw new IOException();
            try {
                request("account",null,previous,null);
                throw new IOException();
            } catch (Problem revoked) {
                if (!"revoked".equals(revoked.code)) throw new IOException();
            }
        }
        String verifier = GoogleContract.verifier();
        JSONObject json = new JSONObject().put("challenge",GoogleContract.challenge(verifier));
        return new Start(verifier,request("google/start",json,"",null));
    }

    static Finish finish(Start start, JSONObject profile) throws Exception {
        profile.put("handle",start.handle).put("verifier",start.verifier);
        List<String> headers = new ArrayList<>();
        return new Finish(request("google/finish",profile,"",headers),headers);
    }

    private static JSONObject request(String path, JSONObject body, String previous, List<String> headers)
            throws Exception {
        // Android WebView has a separate cookie store. Do not proceed if a
        // process-wide network cookie handler could also read or write the login.
        if (CookieHandler.getDefault() != null || Thread.currentThread().isInterrupted()) throw new IOException();
        URL endpoint = new URL(GoogleContract.API + path);
        HttpsURLConnection connection = (HttpsURLConnection) endpoint.openConnection();
        connection.setConnectTimeout(12000);
        connection.setReadTimeout(20000);
        connection.setUseCaches(false);
        connection.setInstanceFollowRedirects(false);
        connection.setRequestProperty("Accept","application/json");
        try {
            if (body == null) {
                connection.setRequestProperty("Cookie",GoogleContract.SESSION + "=" + previous);
            } else {
                byte[] bytes = body.toString().getBytes(StandardCharsets.UTF_8);
                if (bytes.length > LIMIT) throw new IOException();
                connection.setRequestMethod("POST");
                connection.setDoOutput(true);
                connection.setFixedLengthStreamingMode(bytes.length);
                connection.setRequestProperty("Content-Type","application/json");
                try (OutputStream out = connection.getOutputStream()) { out.write(bytes); }
            }
            int status = connection.getResponseCode();
            String type = connection.getContentType();
            if (type == null || !"application/json".equalsIgnoreCase(type.split(";",2)[0].trim())
                    || connection.getContentLengthLong() > LIMIT || status >= 300 && status < 400
                    || !endpoint.toExternalForm().equals(connection.getURL().toExternalForm())) throw new IOException();
            JSONObject reply;
            try (InputStream in = status == 200 ? connection.getInputStream() : connection.getErrorStream();
                 ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
                if (in == null) throw new IOException();
                byte[] buffer = new byte[4096];
                int n;
                while ((n = in.read(buffer)) != -1) {
                    if (bytes.size() + n > LIMIT) throw new IOException();
                    bytes.write(buffer,0,n);
                }
                reply = new JSONObject(new String(bytes.toByteArray(),StandardCharsets.UTF_8));
            }
            if (status != 200) {
                String code = reply.optString("code");
                if (body == null && status == 401 && "sign_in_required".equals(code)) throw new Problem("revoked");
                if (body != null && "google_existing".equals(code)) throw new Problem("existing");
                if (body != null && ("invalid_phone".equals(code) || "invalid_name".equals(code)
                        || "customer_detail_invalid".equals(code))) throw new Problem("details");
                throw new IOException();
            }
            if (headers != null) {
                for (Map.Entry<String,List<String>> field : connection.getHeaderFields().entrySet()) {
                    if ("Set-Cookie".equalsIgnoreCase(field.getKey())) headers.addAll(field.getValue());
                }
            }
            return reply;
        } finally { connection.disconnect(); }
    }
}
