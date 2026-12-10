package com.farmverse.farm.controller;

import com.farmverse.farm.security.FarmAccessService;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.jdbc.core.namedparam.MapSqlParameterSource;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.client.HttpStatusCodeException;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientException;
import org.springframework.web.server.ResponseStatusException;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Authenticated proxy to the Gemini RAG service so the browser never talks to it (or its key) directly.
 * Each question is sent together with a text snapshot of the caller's own farm data (crops, plots,
 * irrigation, tasks, inventory) so answers refer to what is actually on the farm.
 */
@RestController
@RequestMapping("/api/assistant")
public class AssistantController {
    private static final int ROW_LIMIT = 40;

    private final RestClient client;
    private final NamedParameterJdbcTemplate jdbc;
    private final FarmAccessService farmAccess;

    public AssistantController(@Value("${ai.service.url:http://localhost:8000}") String baseUrl,
                               NamedParameterJdbcTemplate jdbc, FarmAccessService farmAccess) {
        SimpleClientHttpRequestFactory factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(3000);
        factory.setReadTimeout(30000);
        this.client = RestClient.builder().baseUrl(baseUrl).requestFactory(factory).build();
        this.jdbc = jdbc;
        this.farmAccess = farmAccess;
    }

    @PostMapping("/chat")
    public Map<?, ?> chat(@RequestBody Map<String, Object> body) {
        Long farmId = null;
        Object rawFarm = body.get("farmId");
        if (rawFarm instanceof Number n) farmId = n.longValue();
        else if (rawFarm instanceof String s && s.matches("\\d{1,18}")) farmId = Long.parseLong(s);

        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("question", body.get("question"));
        payload.put("context", farmContext(farmId));
        try {
            Map<?, ?> response = client.post().uri("/chat").body(payload).retrieve().body(Map.class);
            return response == null ? Map.of() : response;
        } catch (HttpStatusCodeException e) {
            if (e.getStatusCode().is4xxClientError()) {
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "The assistant could not understand that question");
            }
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "The assistant reached its AI provider but the provider returned an error. Check GEMINI_API_KEY and the model name in the ai service logs.");
        } catch (RestClientException e) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "The assistant service is unavailable");
        }
    }

    /** Plain-text snapshot of the farms the caller may read (one farm when farmId is given). */
    String farmContext(Long farmId) {
        FarmAccessService.Scope scope = farmAccess.scope(farmId);
        MapSqlParameterSource p = new MapSqlParameterSource("ids", scope.ids());
        StringBuilder sb = new StringBuilder();

        List<Map<String, Object>> farms = jdbc.queryForList(
                "select id, name, village, district, state, total_area_acres from farms where id in (:ids) order by id", p);
        if (farms.isEmpty()) return "";
        sb.append("Today's date: ").append(jdbc.queryForObject("select current_date::text", p, String.class)).append('\n');
        for (Map<String, Object> f : farms) {
            sb.append("FARM ").append(f.get("name")).append(" (").append(join(f.get("village"), f.get("district"), f.get("state")))
                    .append("), total ").append(f.get("total_area_acres")).append(" acres\n");
        }
        section(sb, "PLOTS", """
                select p.name, p.area_acres as acres, p.soil_type as soil, f.name as farm
                from plots p join farms f on f.id = p.farm_id where p.farm_id in (:ids) order by p.id""", p);
        section(sb, "CROPS", """
                select name, variety, field_name as field, area_acres as acres, planting_date as planted,
                       expected_harvest_date as harvest_due, growth_stage as stage, status, notes
                from crops where farm_id in (:ids) order by status, expected_harvest_date nulls last""", p);
        section(sb, "IRRIGATION (upcoming/recent)", """
                select c.name as crop, i.scheduled_date as date, i.water_liters as liters, i.method, i.status
                from irrigation_schedules i join crops c on c.id = i.crop_id
                where i.farm_id in (:ids) and i.scheduled_date >= current_date - 7
                order by i.scheduled_date""", p);
        section(sb, "OPEN TASKS", """
                select title, task_type as type, due_date, status from tasks
                where farm_id in (:ids) and status in ('OPEN','IN_PROGRESS') order by due_date nulls last""", p);
        section(sb, "INVENTORY", """
                select name, category, quantity, unit, reorder_level, expiry_date
                from inventory_items where farm_id in (:ids) order by name""", p);
        section(sb, "HARVEST HISTORY", """
                select h.crop_name as crop, h.harvest_date as date, h.quantity_kg as kg, h.quality
                from harvest_records h join crops c on c.id = h.crop_id
                where c.farm_id in (:ids) order by h.harvest_date desc""", p);
        section(sb, "LATEST SOIL TESTS", """
                select pl.name as plot, s.test_date as date, s.ph, s.nitrogen, s.phosphorus, s.potassium
                from soil_tests s join plots pl on pl.id = s.plot_id
                where pl.farm_id in (:ids) order by s.test_date desc""", p);
        return sb.toString();
    }

    private void section(StringBuilder sb, String title, String sql, MapSqlParameterSource p) {
        List<Map<String, Object>> rows = jdbc.queryForList(sql + " limit " + ROW_LIMIT, p);
        sb.append('\n').append(title).append(rows.isEmpty() ? ": none recorded\n" : ":\n");
        for (Map<String, Object> row : rows) {
            StringBuilder line = new StringBuilder("- ");
            row.forEach((k, v) -> {
                if (v != null && !v.toString().isBlank()) line.append(k).append('=').append(v).append("; ");
            });
            sb.append(line).append('\n');
        }
    }

    private static String join(Object... parts) {
        StringBuilder sb = new StringBuilder();
        for (Object part : parts) {
            if (part == null || part.toString().isBlank()) continue;
            if (!sb.isEmpty()) sb.append(", ");
            sb.append(part);
        }
        return sb.toString();
    }
}
